#include "all.h"
#include "sigil.h"

/* Rematerialization of constants, after instruction selection and before
 * spilling.
 *
 * GVN and GCM give every distinct constant one definition, hoisted to
 * where it dominates all its uses: often the entry block. A
 * `%c = copy 56` or `%a = copy $sym` there is then live across the whole
 * function, and in a large one it is spilled and reloaded, and pins a
 * register through every loop it crosses. A constant is cheaper to make
 * again than to keep: here each block that uses one gets its own copy,
 * right before its first use there (a phi's argument at the start of the
 * predecessor), and the hoisted definition goes away. Isel makes a constant
 * once per use: uses at most NShare instructions apart, with no call
 * between, take one copy. */

enum { NShare = 8 };

/* the constant a tmp holds when it is defined once, by a copy of the
 * constant or of a tmp that holds it (GCM leaves chains of such copies),
 * and is never used through an addressing mode or by a jump; else R */
static Ref
constof(Fn *fn, int t, uchar *inmem, Ref *cand, int *candop, int *op)
{
	Tmp *tmp = &fn->tmp[t];
	Ins *d = tmp->def;
	Use *u;
	Ref r;

	if (tmp->ndef != 1 || !d || inmem[t] || tmp->slot != -1)
		return R;
	/* arm64 isel's loop constants (fphoist): costly to make, used in a
	 * loop; made again per block they would be made per iteration */
	if (tmp->name && strncmp(tmp->name, "fpc", 3) == 0 && !skip("rematfpc"))
		return R;
	*op = Ocopy;
	/* amd64's isel makes a symbol's address an addr (lea) */
	if (d->op == Oaddr && rtype(d->arg[0]) == RCon
	&& fn->con[d->arg[0].val].type == CAddr)
		*op = Oaddr;
	else if (d->op != Ocopy)
		return R;
	r = d->arg[0];
	/* the same class, not only the same kind: an l copy of a w tmp (arm64
	 * isel makes an extuw one) holds the w constant zero-extended, and a
	 * copy of the constant itself at l would sign-extend it */
	if (*op == Ocopy && rtype(r) == RTmp && r.val >= Tmp0
	&& fn->tmp[r.val].cls == tmp->cls) {
		*op = candop[r.val];
		r = cand[r.val];
	}
	if (rtype(r) != RCon || fn->con[r.val].type == CUndef)
		return R;
	for (u=tmp->use; u<&tmp->use[tmp->nuse]; u++)
		if (u->type == UJmp)
			return R;
	return r;
}

void
remat(Fn *fn)
{
	Blk *b, *p;
	Phi *ph;
	Ins *i, *ib;
	Ref *cand, r;
	int *candop;
	uint *memn;
	uchar *inmem;
	uint *stamp;
	int *local;
	struct { uint at; int t; } *con; /* the last copy of each constant */
	uint at;
	uint n, nt, a, k, ncand;
	int t, t0, ntmp;
	struct { Blk *b; Ref to; Ref con; int cls, op; } *tail;
	uint ntail;

	filluse(fn);
	ntmp = fn->ntmp;
	/* an addressing mode (amd64) that one instruction alone uses can
	 * take the block's copy; one that several share cannot */
	memn = emalloc((fn->nmem + 1) * sizeof memn[0]);
	memset(memn, 0, (fn->nmem + 1) * sizeof memn[0]);
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (a=0; a<2; a++)
				if (rtype(i->arg[a]) == RMem)
					memn[i->arg[a].val]++;
	inmem = emalloc(ntmp);
	memset(inmem, 0, ntmp);
	for (n=0; n<fn->nmem; n++) {
		if (memn[n] <= 1)
			continue;
		if (rtype(fn->mem[n].base) == RTmp)
			inmem[fn->mem[n].base.val] = 1;
		if (rtype(fn->mem[n].index) == RTmp)
			inmem[fn->mem[n].index.val] = 1;
	}
	cand = emalloc(ntmp * sizeof cand[0]);
	candop = emalloc(ntmp * sizeof candop[0]);
	ncand = 0;
	for (t=0; t<ntmp; t++)
		cand[t] = R;
	/* to a fixpoint: a chain's copies need not come in tmp order */
	for (k=1; k;) {
		k = 0;
		for (t=Tmp0; t<ntmp; t++)
			if (req(cand[t], R)) {
				cand[t] = constof(fn, t, inmem, cand, candop, &candop[t]);
				if (!req(cand[t], R)) {
					k = 1;
					ncand++;
				}
			}
	}
	free(inmem);
	free(memn);
	if (!ncand) {
		free(cand);
		free(candop);
		return;
	}

	/* phi arguments: a copy in the predecessor */
	tail = emalloc(sizeof tail[0]);
	ntail = 0;
	for (b=fn->start; b; b=b->link)
		for (ph=b->phi; ph; ph=ph->link)
			for (a=0; a<ph->narg; a++) {
				r = ph->arg[a];
				if (rtype(r) != RTmp || req(cand[r.val], R))
					continue;
				t = r.val;
				tail = realloc(tail, (ntail + 1) * sizeof tail[0]);
				tail[ntail].b = ph->blk[a];
				tail[ntail].to = newtmp("rm", fn->tmp[t].cls, fn);
				tail[ntail].con = cand[t];
				tail[ntail].op = candop[t];
				tail[ntail].cls = fn->tmp[t].cls;
				ph->arg[a] = tail[ntail].to;
				ntail++;
			}

	/* uses in instructions: one copy per block, before the first use */
	stamp = emalloc(ntmp * sizeof stamp[0]);
	local = emalloc(ntmp * sizeof local[0]);
	memset(stamp, 0, ntmp * sizeof stamp[0]);
	con = emalloc((fn->ncon + 1) * sizeof con[0]);
	memset(con, 0, (fn->ncon + 1) * sizeof con[0]);
	at = NShare;
	ib = vnew(0, sizeof(Ins), PHeap);
	for (b=fn->start; b; b=b->link) {
		nt = 0;
		at += NShare + 1;
		/* a phi argument's copy opens its predecessor: at the end it
		 * could fall between a compare and the jump on its flags (and
		 * amd64 makes a 0 with xor, which sets them) */
		for (k=0; k<ntail; k++) {
			p = tail[k].b;
			if (p != b)
				continue;
			vgrow(&ib, ++nt);
			ib[nt-1] = (Ins){.op = tail[k].op, .cls = tail[k].cls,
				.to = tail[k].to, .arg = {tail[k].con, R}};
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			/* the hoisted definition itself goes */
			if ((i->op == Ocopy || i->op == Oaddr) && rtype(i->to) == RTmp
			&& i->to.val < (uint)ntmp && !req(cand[i->to.val], R))
				continue;
			at += i->op == Ocall || i->op == Osyscall ? NShare + 1 : 1;
			for (a=0; a<4; a++) {
				Ref *pr;
				if (a < 2)
					pr = &i->arg[a];
				else if (rtype(i->arg[0]) == RMem || rtype(i->arg[1]) == RMem) {
					Mem *m = &fn->mem[(rtype(i->arg[0]) == RMem ? i->arg[0] : i->arg[1]).val];
					pr = a == 2 ? &m->base : &m->index;
				} else
					break;
				r = *pr;
				if (rtype(r) != RTmp || r.val >= (uint)ntmp
				|| req(cand[r.val], R))
					continue;
				t0 = r.val;
				k = cand[t0].val;
				if (stamp[t0] != b->id + 1 && at - con[k].at <= NShare
				&& candop[t0] == Ocopy
				&& fn->tmp[con[k].t].cls == fn->tmp[t0].cls
				&& !skip("conshare")) {
					stamp[t0] = b->id + 1;
					local[t0] = con[k].t;
				}
				if (stamp[t0] != b->id + 1) {
					stamp[t0] = b->id + 1;
					local[t0] = newtmp("rm", fn->tmp[t0].cls, fn).val;
					vgrow(&ib, ++nt);
					ib[nt-1] = (Ins){.op = candop[t0], .cls = fn->tmp[t0].cls,
						.to = TMP(local[t0]), .arg = {cand[t0], R}};
				}
				if (candop[t0] == Ocopy) {
					con[k].at = at;
					con[k].t = local[t0];
				}
				*pr = TMP(local[t0]);
			}
			vgrow(&ib, ++nt);
			ib[nt-1] = *i;
		}
		idup(b, ib, nt);
	}
	vfree(ib);
	free(stamp);
	free(local);
	free(con);
	free(tail);
	free(cand);
	free(candop);
	filluse(fn);
	if (debug['R'] && debug['V']) {
		fprintf(stderr, "\n> After rematerialization:\n");
		printfn(fn, stderr);
	}
}

/* Copies, and phis that stand for one value: every argument is that value or the
 * phi itself. Load elimination builds them by the thousand (a forwarded
 * load becomes a phi at every join on its way), and later passes leave
 * many as phi(%x, self) around a loop, where each one holds a register,
 * or a spill slot written on every iteration. They become %x, to a
 * fixpoint. With copies, run after the optimizations (after the sigIL
 * metadata check) and before ABI lowering; without, before LICM, which
 * sees a phi(%x, self) as a value that changes around the loop. */
static Ref
subst(Ref *sub, Ref r)
{
	while (rtype(r) == RTmp && !req(sub[r.val], R))
		r = sub[r.val];
	return r;
}

static int
sametype(Fn *fn, Ref a, Ref b)
{
	SigilType *x = fn->tmp[a.val].sigil_ty, *y = fn->tmp[b.val].sigil_ty;

	if (!sigil_type_is_address(x) && !sigil_type_is_address(y))
		return 1;
	return x && y && sigil_type_is_address(x) && sigil_type_is_address(y);
}

void
phisimpl(Fn *fn, int copies)
{
	Blk *b;
	Phi *p, **pp;
	Ins *i;
	Ref *sub, r, a;
	uint n, k;
	int changed, any;

	filluse(fn);
	sub = emalloc(fn->ntmp * sizeof sub[0]);
	for (n=0; n<(uint)fn->ntmp; n++)
		sub[n] = R;
	any = 0;
	if (copies)
	/* copies of a tmp in the same class: after verify_sigil_ssa the
	 * pointer types that kept them apart (a bitcast is a copy) no longer
	 * matter, and each left in costs a move */
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Ocopy && rtype(i->to) == RTmp
			&& rtype(i->arg[0]) == RTmp && i->arg[0].val >= Tmp0
			&& i->to.val >= Tmp0
			&& fn->tmp[i->arg[0].val].cls == i->cls
			&& fn->tmp[i->to.val].ndef == 1) {
				sub[i->to.val] = i->arg[0];
				*i = (Ins){.op = Onop};
				any = 1;
			}
	do {
		changed = 0;
		for (b=fn->start; b; b=b->link)
			for (pp=&b->phi; (p=*pp);) {
				r = R;
				for (k=0; k<p->narg; k++) {
					a = subst(sub, p->arg[k]);
					if (req(a, p->to))
						continue;
					if (req(r, R))
						r = a;
					else if (!req(a, r))
						break;
				}
				if (k == p->narg && !req(r, R) && !copies
				&& rtype(r) == RTmp && !sametype(fn, p->to, r))
					k = 0;   /* the sigIL check still to come would see
					          * a pointer change type */
				if (k == p->narg && !req(r, R)
				&& (rtype(r) != RTmp || fn->tmp[r.val].cls == p->cls
				    || KBASE(fn->tmp[r.val].cls) == KBASE(p->cls))) {
					sub[p->to.val] = r;
					*pp = p->link;
					changed = any = 1;
				} else
					pp = &p->link;
			}
	} while (changed);
	if (any)
		for (b=fn->start; b; b=b->link) {
			for (p=b->phi; p; p=p->link)
				for (k=0; k<p->narg; k++)
					p->arg[k] = subst(sub, p->arg[k]);
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				for (k=0; k<2; k++)
					i->arg[k] = subst(sub, i->arg[k]);
			b->jmp.arg = subst(sub, b->jmp.arg);
		}
	free(sub);
}
