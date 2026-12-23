#include "all.h"
#include "sigil.h"

Blk *
newblk()
{
	static Blk z;
	Blk *b;

	b = alloc(sizeof *b);
	*b = z;
	b->ins = vnew(0, sizeof b->ins[0], PFn);
	b->pred = vnew(0, sizeof b->pred[0], PFn);
	return b;
}

static int
issw(Blk *b, Blk *t)
{
	uint k;

	for (k=0; k<b->nsw; k++)
		if (b->sw[k] == t)
			return 1;
	return 0;
}

/* is sw[k] a repeat of an earlier table entry? */
static int
issw1(Blk *b, uint k)
{
	uint j;

	for (j=0; j<k; j++)
		if (b->sw[j] == b->sw[k])
			return 1;
	return 0;
}

static void
fixphis(Fn *f)
{
	Blk *b, *bp;
	Phi *p;
	uint n, n0;

	for (b=f->start; b; b=b->link) {
		assert(b->id < f->nblk);
		for (p=b->phi; p; p=p->link) {
			for (n=n0=0; n<p->narg; n++) {
				bp = p->blk[n];
				if (bp->id != -1u)
				if (bp->s1 == b || bp->s2 == b || issw(bp, b)) {
					p->blk[n0] = bp;
					p->arg[n0] = p->arg[n];
					n0++;
				}
			}
			assert(n0 > 0);
			p->narg = n0;
		}
	}
}

static void
addpred(Blk *bp, Blk *b)
{
	vgrow(&b->pred, ++b->npred);
	b->pred[b->npred-1] = bp;
}

void
fillpreds(Fn *f)
{
	Blk *b;
	uint k;

	for (b=f->start; b; b=b->link)
		b->npred = 0;
	for (b=f->start; b; b=b->link) {
		if (b->s1)
			addpred(b, b->s1);
		if (b->s2 && b->s2 != b->s1)
			addpred(b, b->s2);
		for (k=0; k<b->nsw; k++)
			if (b->sw[k] != b->s1 && !issw1(b, k))
				addpred(b, b->sw[k]);
	}
}

static void
porec(Blk *b, uint *npo)
{
	Blk *s1, *s2;
	uint k;

	if (!b || b->id != -1u)
		return;
	b->id = 0; /* marker */
	s1 = b->s1;
	s2 = b->s2;
	if (s1 && s2 && s1->loop > s2->loop) {
		s1 = b->s2;
		s2 = b->s1;
	}
	porec(s1, npo);
	porec(s2, npo);
	for (k=0; k<b->nsw; k++)
		porec(b->sw[k], npo);
	b->id = (*npo)++;
}

static void
fillrpo(Fn *f)
{
	Blk *b, **p;

	for (b=f->start; b; b=b->link)
		b->id = -1u;
	f->nblk = 0;
	porec(f->start, &f->nblk);
	vgrow(&f->rpo, f->nblk);
	for (p=&f->start; (b=*p);) {
		if (b->id == -1u) {
			*p = b->link;
		} else {
			b->id = f->nblk-b->id-1;
			f->rpo[b->id] = b;
			p = &b->link;
		}
	}
}

/* fill rpo, preds; prune dead blks */
void
fillcfg(Fn *f)
{
	fillrpo(f);
	fillpreds(f);
	fixphis(f);
}

/* for dominators computation, read
 * "A Simple, Fast Dominance Algorithm"
 * by K. Cooper, T. Harvey, and K. Kennedy.
 */

static Blk *
inter(Blk *b1, Blk *b2)
{
	Blk *bt;

	if (b1 == 0)
		return b2;
	while (b1 != b2) {
		if (b1->id < b2->id) {
			bt = b1;
			b1 = b2;
			b2 = bt;
		}
		while (b1->id > b2->id) {
			b1 = b1->idom;
			assert(b1);
		}
	}
	return b1;
}

void
filldom(Fn *fn)
{
	Blk *b, *d;
	int ch;
	uint n, p;

	for (b=fn->start; b; b=b->link) {
		b->idom = 0;
		b->dom = 0;
		b->dlink = 0;
	}
	do {
		ch = 0;
		for (n=1; n<fn->nblk; n++) {
			b = fn->rpo[n];
			d = 0;
			for (p=0; p<b->npred; p++)
				if (b->pred[p]->idom
				||  b->pred[p] == fn->start)
					d = inter(d, b->pred[p]);
			if (d != b->idom) {
				ch++;
				b->idom = d;
			}
		}
	} while (ch);
	for (b=fn->start; b; b=b->link)
		if ((d=b->idom)) {
			assert(d != b);
			b->dlink = d->dom;
			d->dom = b;
		}
}

int
sdom(Blk *b1, Blk *b2)
{
	assert(b1 && b2);
	if (b1 == b2)
		return 0;
	while (b2->id > b1->id)
		b2 = b2->idom;
	return b1 == b2;
}

int
dom(Blk *b1, Blk *b2)
{
	return b1 == b2 || sdom(b1, b2);
}

static void
addfron(Blk *a, Blk *b)
{
	uint n;

	for (n=0; n<a->nfron; n++)
		if (a->fron[n] == b)
			return;
	if (!a->nfron)
		a->fron = vnew(++a->nfron, sizeof a->fron[0], PFn);
	else
		vgrow(&a->fron, ++a->nfron);
	a->fron[a->nfron-1] = b;
}

/* fill the dominance frontier */
void
fillfron(Fn *fn)
{
	Blk *a, *b;
	uint k;

	for (b=fn->start; b; b=b->link)
		b->nfron = 0;
	for (b=fn->start; b; b=b->link) {
		if (b->s1)
			for (a=b; !sdom(a, b->s1); a=a->idom)
				addfron(a, b->s1);
		if (b->s2)
			for (a=b; !sdom(a, b->s2); a=a->idom)
				addfron(a, b->s2);
		for (k=0; k<b->nsw; k++)
			for (a=b; !sdom(a, b->sw[k]); a=a->idom)
				addfron(a, b->sw[k]);
	}
}

static void
loopmark(Blk *hd, Blk *b, void f(Blk *, Blk *))
{
	uint p;

	if (b->id < hd->id || b->visit == hd->id)
		return;
	b->visit = hd->id;
	f(hd, b);
	for (p=0; p<b->npred; ++p)
		loopmark(hd, b->pred[p], f);
}

void
loopiter(Fn *fn, void f(Blk *, Blk *))
{
	uint n, p;
	Blk *b;

	for (b=fn->start; b; b=b->link)
		b->visit = -1u;
	for (n=0; n<fn->nblk; ++n) {
		b = fn->rpo[n];
		for (p=0; p<b->npred; ++p)
			if (b->pred[p]->id >= n)
				loopmark(b, b->pred[p], f);
	}
}

/* dominator tree depth */
void
filldepth(Fn *fn)
{
	Blk *b, *d;
	int depth;

	for (b=fn->start; b; b=b->link)
		b->depth = -1;

	fn->start->depth = 0;

	for (b=fn->start; b; b=b->link) {
		if (b->depth != -1)
			continue;
		depth = 1;
		for (d=b->idom; d->depth==-1; d=d->idom)
			depth++;
		depth += d->depth;
		b->depth = depth;
		for (d=b->idom; d->depth==-1; d=d->idom)
			d->depth = --depth;
	}
}

/* least common ancestor in dom tree */
Blk *
lca(Blk *b1, Blk *b2)
{
	if (!b1)
		return b2;
	if (!b2)
		return b1;
	while (b1->depth > b2->depth)
		b1 = b1->idom;
	while (b2->depth > b1->depth)
		b2 = b2->idom;
	while (b1 != b2) {
		b1 = b1->idom;
		b2 = b2->idom;
	}
	return b1;
}

void
multloop(Blk *hd, Blk *b)
{
	(void)hd;
	b->loop *= 10;
}

void
fillloop(Fn *fn)
{
	Blk *b;

	for (b=fn->start; b; b=b->link)
		b->loop = 1;
	loopiter(fn, multloop);
}

static void
uffind(Blk **pb, Blk **uf)
{
	Blk **pb1;

	pb1 = &uf[(*pb)->id];
	if (*pb1) {
		uffind(pb1, uf);
		*pb = *pb1;
	}
}

/* requires rpo and no phis, breaks cfg */
void
simpljmp(Fn *fn)
{

	Blk **uf; /* union-find */
	Blk **p, *b, *ret;
	uint k;

	ret = newblk();
	ret->id = fn->nblk++;
	ret->jmp.type = Jret0;
	uf = emalloc(fn->nblk * sizeof uf[0]);
	for (b=fn->start; b; b=b->link) {
		assert(!b->phi);
		if (b->jmp.type == Jret0) {
			b->jmp.type = Jjmp;
			b->s1 = ret;
		}
		if (b->nins == 0)
		if (b->jmp.type == Jjmp) {
			uffind(&b->s1, uf);
			if (b->s1 != b)
				uf[b->id] = b->s1;
		}
	}
	for (p=&fn->start; (b=*p); p=&b->link) {
		if (b->s1)
			uffind(&b->s1, uf);
		if (b->s2)
			uffind(&b->s2, uf);
		for (k=0; k<b->nsw; k++)
			uffind(&b->sw[k], uf);
		if (b->s1 && b->s1 == b->s2) {
			b->jmp.type = Jjmp;
			b->s2 = 0;
		}
	}
	*p = ret;
	free(uf);
}

/* Loop rotation after register allocation (-O2): a latch ending in
 * `jmp H` back to a small header that ends in a conditional jump gets a
 * copy of the header, so each iteration runs one conditional branch
 * instead of a test at the top and a jump at the bottom.  There are no
 * phis here and the registers at the latch's end are the header's entry
 * state, so the copy computes the same thing.  Requires ids in rpo
 * order (a back edge goes to a smaller or equal id); breaks cfg. */
void
rotloops(Fn *fn)
{
	Blk *b, *h;
	Ins *ins;

	for (b=fn->start; b; b=b->link) {
		if (b->jmp.type != Jjmp || !(h = b->s1) || h == b
		|| h == fn->start || h->id > b->id
		|| h->nins > 6 || h->nsw || h->s1 == h || h->s2 == h
		|| !(h->jmp.type == Jjnz || INRANGE(h->jmp.type, Jjf, Jjf1)))
			continue;
		ins = alloc((b->nins + h->nins) * sizeof ins[0]);
		icpy(icpy(ins, b->ins, b->nins), h->ins, h->nins);
		b->ins = ins;
		b->nins += h->nins;
		b->jmp = h->jmp;
		b->s1 = h->s1;
		b->s2 = h->s2;
	}
}

static int
reachrec(Blk *b, Blk *to)
{
	uint k;

	if (b == to)
		return 1;
	if (!b || b->visit)
		return 0;

	b->visit = 1;
	if (reachrec(b->s1, to))
		return 1;
	if (reachrec(b->s2, to))
		return 1;
	for (k=0; k<b->nsw; k++)
		if (reachrec(b->sw[k], to))
			return 1;

	return 0;
}

/* Blk.visit needs to be clear at entry */
int
reaches(Fn *fn, Blk *b, Blk *to)
{
	int r;

	assert(to);
	r = reachrec(b, to);
	for (b=fn->start; b; b=b->link)
		b->visit = 0;
	return r;
}

/* can b reach 'to' not through excl
 * Blk.visit needs to be clear at entry */
int
reachesnotvia(Fn *fn, Blk *b, Blk *to, Blk *excl)
{
	excl->visit = 1;
	return reaches(fn, b, to);
}

int
ifgraph(Blk *ifb, Blk **pthenb, Blk **pelseb, Blk **pjoinb)
{
	Blk *s1, *s2, **t;

	if (ifb->jmp.type != Jjnz)
		return 0;

	s1 = ifb->s1;
	s2 = ifb->s2;
	if (s1->id > s2->id) {
		s1 = ifb->s2;
		s2 = ifb->s1;
		t = pthenb;
		pthenb = pelseb;
		pelseb = t;
	}
	if (s1 == s2)
		return 0;

	if (s1->jmp.type != Jjmp || s1->npred != 1)
		return 0;

	if (s1->s1 == s2) {
		/* if-then / if-else */
		if (s2->npred != 2)
			return 0;
		*pthenb = s1;
		*pelseb = ifb;
		*pjoinb = s2;
		return 1;
	}

	if (s2->jmp.type != Jjmp || s2->npred != 1)
		return 0;
	if (s1->s1 != s2->s1 || s1->s1->npred != 2)
		return 0;

	assert(s1->s1 != ifb);
	*pthenb = s1;
	*pelseb = s2;
	*pjoinb = s1->s1;
	return 1;
}

typedef struct Jmp Jmp;

struct Jmp {
	int type;
	Ref arg;
	Blk *s1, *s2;
	Blk **sw;
	uint nsw;
};

static int
jmpeq(Jmp *a, Jmp *b)
{
	if (a->type == Jswitch || b->type == Jswitch)
		return 0;
	return a->type == b->type && req(a->arg, b->arg)
		&& a->s1 == b->s1 && a->s2 == b->s2;
}

static int
jmpnophi(Jmp *j)
{
	if (j->s1 && j->s1->phi)
		return 0;
	if (j->s2 && j->s2->phi)
		return 0;
	return 1;
}

/* Bypass an empty, single-predecessor jump block on one outgoing edge.
 * Preserve destination phis, and only merge duplicate incoming values when
 * the source already reaches the destination by another edge. */
static int
threadedge(Blk *from, Blk **pe)
{
	Blk *via, *to;
	Phi *p;
	Ins *i;
	uint n, m;

	via = *pe;
	if (!via || via == from || via->id == -1u || via->npred != 1
	|| via->pred[0] != from || via->phi || via->jmp.type != Jjmp)
		return 0;
	for (i=via->ins; i<&via->ins[via->nins]; i++)
		if (i->op != Onop && i->op != Odbgloc)
			return 0;
	if (!via->s1 || via->s1 == via || via->s1 == from
	|| via->s1->id == -1u)
		return 0;
	to = via->s1;

	/* Check every phi before mutating any of them. */
	for (p=to->phi; p; p=p->link) {
		n = phiargn(p, via);
		m = phiargn(p, from);
		if (n == -1u && m == -1u)
			return 0;
		if (n != -1u && m != -1u && !req(p->arg[n], p->arg[m]))
			return 0;
	}
	for (p=to->phi; p; p=p->link) {
		n = phiargn(p, via);
		if (n == -1u)
			continue; /* another edge from this block was threaded already */
		m = phiargn(p, from);
		if (m != -1u) {
			memmove(&p->arg[n], &p->arg[n+1],
				(p->narg-n-1) * sizeof p->arg[0]);
			memmove(&p->blk[n], &p->blk[n+1],
				(p->narg-n-1) * sizeof p->blk[0]);
			p->narg--;
		} else
			p->blk[n] = from;
	}
	*pe = to;
	via->npred = 0;  /* dead: threadcfg must not thread its own edge */
	return 1;
}

/* Thread trivial edges only after the snapshot-based simplification loop.
 * Refresh predecessor counts between rounds: bypassing one edge can make a
 * trampoline unreachable, and stale npred values must never let another
 * rewrite absorb a block that still has incoming edges. */
static void
threadcfg(Fn *fn)
{
	Blk *b;
	int ch;

	do {
		ch = 0;
		for (b=fn->start; b; b=b->link) {
		/* bypassed in this round: the block after it has the live
		 * edge as its predecessor, but not in pred[] yet, and moving
		 * its phi entry to this dead block would lose the value */
		if (b != fn->start && !b->npred)
			continue;
		switch (b->jmp.type) {
		case Jjmp:
			if (threadedge(b, &b->s1))
				ch = 1;
			break;
		case Jjnz:
			if (threadedge(b, &b->s1))
				ch = 1;
			if (threadedge(b, &b->s2))
				ch = 1;
			if (b->s1 == b->s2) {
				b->jmp.type = Jjmp;
				b->jmp.arg = R;
				b->s2 = 0;
				ch = 1;
			}
			break;
		}
		}
		if (ch)
			fillcfg(fn);
	} while (ch);
}

static void
lowerphis(Fn *fn)
{
	Ins cpy;
	Blk *b, *bb;
	Phi *p;

	cpy = (Ins){.op = Ocopy};
	for (b=fn->start; b; b=b->link)
		if (b->npred == 1 && b->phi) {
			bb = b->pred[0];
			for (p=b->phi; p; p=p->link) {
				cpy.cls = p->cls;
				cpy.to = p->to;
				cpy.arg[0] = phiarg(p, bb);
				cpy.sigil_ty = p->sigil_ty;
				cpy.sigil_arg_ty[0] =
					sigil_type_is_address(p->sigil_ty)
					? p->sigil_ty : NULL;
				cpy.sigil_arg_ty[1] = NULL;
				addins(&bb->ins, &bb->nins, &cpy);
			}
			b->phi = 0;
		}
}

/* require cfg rpo, breaks use */
void
simplcfg(Fn *fn)
{
	Ins *i;
	Blk *b, *bb, **pb;
	Jmp *jmp, *j, *jj;
	Phi *p;
	int *empty, done, known, take, z;
	int64_t v;
	uint n;

	if (debug['C']) {
		fprintf(stderr, "\n> Before CFG simplification:\n");
		printfn(fn, stderr);
	}

	/* rangejmp() uses the current dominator tree to query edge-sensitive
	 * intervals.  Recompute it here: GVN may have changed the CFG since the
	 * range pass earlier in the pipeline. */
	filldom(fn);
	/* blocks rangejmp() makes unreachable hold nothing a live block
	 * uses: GVN only shares a value across blocks from a dominator */
	rangejmp(fn);
	fillcfg(fn);
	filldom(fn);
	lowerphis(fn);

	jmp = emalloc(fn->nblk * sizeof jmp[0]);
	empty = emalloc(fn->nblk * sizeof empty[0]);
	for (b=fn->start; b; b=b->link) {
		jmp[b->id].type = b->jmp.type;
		jmp[b->id].arg = b->jmp.arg;
		jmp[b->id].s1 = b->s1;
		jmp[b->id].s2 = b->s2;
		jmp[b->id].sw = b->sw;
		jmp[b->id].nsw = b->nsw;
		empty[b->id] = !b->phi;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op != Onop && i->op != Odbgloc) {
				empty[b->id] = 0;
				break;
			}
	}

	do {
		done = 1;
		for (b=fn->start; b; b=b->link) {
			if (b->id == -1u)
				continue;
			j = &jmp[b->id];
			if (j->type == Jjnz && j->s1 == j->s2) {
				j->type = Jjmp;
				j->s2 = 0;
				j->arg = R;
				done = 0;
				continue;
			}
			if (j->type == Jjnz && b->npred == 1) {
				known = 0;
				take = 0;
				if (isconbits(fn, j->arg, &v)) {
					known = 1;
					take = v != 0;
				} else if (zeroval(fn, b, j->arg, Kw, &z)) {
					known = 1;
					take = !z;
				}
				if (known) {
					if (!take)
						j->s1 = j->s2;
					j->type = Jjmp;
					j->s2 = 0;
					j->arg = R;
					done = 0;
					continue;
				}
			}
			if (j->type == Jjmp && j->s1->npred == 1) {
				assert(!j->s1->phi);
				addbins(&b->ins, &b->nins, j->s1);
				empty[b->id] &= empty[j->s1->id];
				jj = &jmp[j->s1->id];
				pb = (Blk*[]){jj->s1, jj->s2, 0};
				for (; (bb=*pb); pb++)
					for (p=bb->phi; p; p=p->link) {
						n = phiargn(p, j->s1);
						p->blk[n] = b;
					}
				j->s1->id = -1u;
				*j = *jj;
				done = 0;
			}
			else if (j->type == Jjnz
			&& empty[j->s1->id] && empty[j->s2->id]
			&& jmpeq(&jmp[j->s1->id], &jmp[j->s2->id])
			&& jmpnophi(&jmp[j->s1->id])) {
				*j = jmp[j->s1->id];
				done = 0;
			}
		}
	} while (!done);

	for (b=fn->start; b; b=b->link)
		if (b->id != -1u) {
			j = &jmp[b->id];
			b->jmp.type = j->type;
			b->jmp.arg = j->arg;
			b->s1 = j->s1;
			b->s2 = j->s2;
			b->sw = j->sw;
			b->nsw = j->nsw;
			assert(!j->s1 || j->s1->id != -1u);
			assert(!j->s2 || j->s2->id != -1u);
		}

	fillcfg(fn);
	threadcfg(fn);
	/* Edge threading can turn a join into a single-predecessor block. */
	lowerphis(fn);
	free(empty);
	free(jmp);

	if (debug['C']) {
		fprintf(stderr, "\n> After CFG simplification:\n");
		printfn(fn, stderr);
	}
}
