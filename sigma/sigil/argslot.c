/*
 * argslot: may a call's by-value aggregate argument (one an ABI passes by
 * reference to a caller-made copy) be passed in its own slot, without the
 * copy? Yes when nobody can see what the callee does to it:
 *   - s is a stack slot that is only stored to (through copies and
 *     constant offsets of its address), every store lies in the block of a
 *     call taking s, before that call (and after the block's previous
 *     one), and each such call gets all of the slot's bytes stored so;
 *     the calls (one Oargc each) are its only other uses. mason's 36-byte
 *     struct, rebuilt by sroa before each call, is the case.
 *   - or s is the buffer a call returns an aggregate in (filled by every
 *     run of that call), used once, as another call's argument.
 * Needs current tmp def/ndef (filluse). Used by arm64/abi.c; SIGIL_SKIP=argslot.
 */
#include "all.h"

enum { MaxArgSlotSize = 256 };

/* the call an argument instruction a belongs to: the next call in b */
static Ins *
callof(Blk *b, Ins *a)
{
	for (; a<&b->ins[b->nins]; a++)
		if (a->op == Ocall)
			return a;
	return 0;
}

enum { MaxSlotCall = 8, MaxDer = 64 };

/* s, the buffer a call d returns an aggregate in (filled by every run of
 * d), used just once, as another call's by-value argument */
static int
retslot1(Fn *fn, Ref s, Ins *d, int64_t size)
{
	Blk *b;
	Ins *i;
	Phi *p;
	uint n, nuse;

	if (req(d->arg[1], R) || typ[d->arg[1].val].size < size)
		return 0;
	nuse = 0;
	for (b=fn->start; b; b=b->link) {
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (n=0; n<2; n++)
				if (req(i->arg[n], s)) {
					if (i->op != Oargc || n != 1)
						return 0;
					nuse++;
				}
		if (req(b->jmp.arg, s))
			return 0;
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (req(p->arg[n], s))
					return 0;
	}
	return nuse == 1;
}

int
argslot_ok(Fn *fn, Ref s, int64_t size)
{
	uchar cov[MaxSlotCall][MaxArgSlotSize];
	Ins *cins[MaxSlotCall];
	Ref der[MaxDer];
	int64_t doff[MaxDer];
	uint nder, k, n, nc, c, pass, nder0;
	Blk *b;
	Ins *i, *d, *best;
	int64_t off, w;

	d = fn->tmp[s.val].def;
	if (fn->tmp[s.val].ndef == 1 && d && d->op == Ocall)
		return retslot1(fn, s, d, size);
	if (fn->tmp[s.val].ndef != 1 || !d || !isalloc(d->op)
	|| rtype(d->arg[0]) != RCon || fn->con[d->arg[0].val].type != CBits
	|| fn->con[d->arg[0].val].bits.i < size || size > MaxArgSlotSize)
		return 0;
	der[0] = s;
	doff[0] = 0;
	nder = 1;
	/* the addresses derived from s (copies, constant offsets) */
	for (pass=0; pass<4; pass++) {
		nder0 = nder;
		for (b=fn->start; b; b=b->link)
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (i->op != Oadd && i->op != Ocopy)
					continue;
				if (rtype(i->to) != RTmp)
					continue;
				for (k=0; k<nder; k++)
					if (req(i->to, der[k]))
						break;
				if (k < nder)
					continue;
				for (k=0; k<nder; k++)
					if (req(i->arg[0], der[k]))
						break;
				if (k == nder)
					continue;
				if (nder == MaxDer)
					return 0;
				if (i->op == Ocopy)
					doff[nder] = doff[k];
				else if (rtype(i->arg[1]) == RCon
				&& fn->con[i->arg[1].val].type == CBits)
					doff[nder] = doff[k] + fn->con[i->arg[1].val].bits.i;
				else
					return 0;
				der[nder++] = i->to;
			}
		if (nder == nder0)
			break;
	}
	/* every use: an Oargc (one per call), a store into it, or a derivation */
	nc = 0;
	for (b=fn->start; b; b=b->link) {
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i == d)
				continue;
			for (n=0; n<2; n++) {
				for (k=0; k<nder; k++)
					if (req(i->arg[n], der[k]))
						break;
				if (k == nder)
					continue;
				if (i->op == Oargc && n == 1) {
					if (nc == MaxSlotCall || !(cins[nc] = callof(b, i)))
						return 0;
					for (c=0; c<nc; c++)
						if (cins[c] == cins[nc])
							return 0; /* twice in one call */
					memset(cov[nc], 0, size);
					nc++;
					continue;
				}
				if (isstore(i->op) && n == 1 && !req(i->arg[0], i->arg[1]))
					continue;
				if (n == 0 && (i->op == Oadd || i->op == Ocopy))
					continue;
				return 0;
			}
		}
		for (k=0; k<nder; k++)
			if (req(b->jmp.arg, der[k]))
				return 0;
		for (Phi *p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				for (k=0; k<nder; k++)
					if (req(p->arg[n], der[k]))
						return 0;
	}
	if (!nc)
		return 0;
	/* each store fills the slot for the next call of its block, and each
	 * call gets all of the slot's bytes so (a callee's changes stay unseen) */
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (!isstore(i->op))
				continue;
			for (k=0; k<nder; k++)
				if (req(i->arg[1], der[k]))
					break;
			if (k == nder)
				continue;
			best = callof(b, i);
			for (c=0; c<nc; c++)
				if (cins[c] == best)
					break;
			if (!best || c == nc)
				return 0;
			w = storesz(i);
			off = doff[k];
			if (off < 0 || off + w > size)
				return 0;
			memset(cov[c] + off, 1, w);
		}
	for (c=0; c<nc; c++)
		for (off=0; off<size; off++)
			if (!cov[c][off])
				return 0;
	return 1;
}
