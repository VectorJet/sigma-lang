#include "all.h"
#include "sigil.h"

static void
aggreg(Blk *hd, Blk *b)
{
	int k;

	/* aggregate looping information at
	 * loop headers */
	bsunion(hd->gen, b->gen);
	for (k=0; k<2; k++)
		if (b->nlive[k] > hd->nlive[k])
			hd->nlive[k] = b->nlive[k];
}

static void
tmpuse(Ref r, int use, int loop, Fn *fn)
{
	Mem *m;
	Tmp *t;

	if (rtype(r) == RMem) {
		m = &fn->mem[r.val];
		tmpuse(m->base, 1, loop, fn);
		tmpuse(m->index, 1, loop, fn);
	}
	else if (rtype(r) == RTmp && r.val >= Tmp0) {
		t = &fn->tmp[r.val];
		t->nuse += use;
		t->ndef += !use;
		t->cost += loop;
	}
}

/* evaluate spill costs of temporaries,
 * this also fills usage information
 * requires rpo, preds
 */
void
fillcost(Fn *fn)
{
	int n;
	uint a;
	Blk *b;
	Ins *i;
	Tmp *t;
	Phi *p;

	loopiter(fn, aggreg);
	if (debug['S']) {
		fprintf(stderr, "\n> Loop information:\n");
		for (b=fn->start; b; b=b->link) {
			for (a=0; a<b->npred; ++a)
				if (b->id <= b->pred[a]->id)
					break;
			if (a != b->npred) {
				fprintf(stderr, "\t%-10s", b->name);
				fprintf(stderr, " (% 3d ", b->nlive[0]);
				fprintf(stderr, "% 3d) ", b->nlive[1]);
				dumpts(b->gen, fn->tmp, stderr);
			}
		}
	}
	for (t=fn->tmp; t-fn->tmp < fn->ntmp; t++) {
		t->cost = t-fn->tmp < Tmp0 ? UINT_MAX : 0;
		t->nuse = 0;
		t->ndef = 0;
	}
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			t = &fn->tmp[p->to.val];
			tmpuse(p->to, 0, 0, fn);
			for (a=0; a<p->narg; a++) {
				n = p->blk[a]->loop;
				t->cost += n;
				tmpuse(p->arg[a], 1, n, fn);
			}
		}
		n = b->loop;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			tmpuse(i->to, 0, n, fn);
			tmpuse(i->arg[0], 1, n, fn);
			tmpuse(i->arg[1], 1, n, fn);
		}
		tmpuse(b->jmp.arg, 1, n, fn);
	}
	if (debug['S']) {
		fprintf(stderr, "\n> Spill costs:\n");
		for (n=Tmp0; n<fn->ntmp; n++)
			fprintf(stderr, "\t%-10s %d\n",
				fn->tmp[n].name,
				fn->tmp[n].cost);
		fprintf(stderr, "\n");
	}
}

static BSet *fst; /* temps to prioritize in registers (for tcmp1) */
static Tmp *tmp;  /* current temporaries (for tcmpX) */
static int ntmp;  /* current # of temps (for limit) */
static int locs;  /* stack size used by locals */
static int slot4; /* next slot of 4 bytes */
static int slot8; /* ditto, 8 bytes */
static BSet mask[2][1]; /* class masks */
static Fn *sfn;   /* the function being spilled (vslot) */

static void
markvslot(int s, int w)
{
	if (s >= sfn->nvslot) {
		int n = s + 16, k;
		char *v = alloc(n);
		for (k = 0; k < sfn->nvslot; k++)
			v[k] = sfn->vslot[k];
		for (; k < n; k++)
			v[k] = 0;
		sfn->vslot = v;
		sfn->nvslot = n;
	}
	sfn->vslot[s] = (char)w;
}

static int
tcmp0(const void *pa, const void *pb)
{
	uint ca, cb;

	ca = tmp[*(int *)pa].cost;
	cb = tmp[*(int *)pb].cost;
	return (cb < ca) ? -1 : (cb > ca);
}

/* Inside a block, who leaves its register is a matter of what that costs
 * against how long the register is free (after Belady's rule and Braun and
 * Hack, "Register Spilling and Live-Range Splitting for SSA-Form
 * Programs"). Blocks are walked backwards: a value evicted at an
 * instruction is reloaded just after it, and its register is free up to
 * the value's occurrence before. The reload is one load; a value with no
 * slot yet costs its store as well. A sum's running value in straight-line
 * code has one definition and one use, so by the whole function's count it
 * is the cheapest of all, and yet the next to be needed. */
typedef struct {
	int pos, prev;
} Occ;

static Occ *occ;     /* occurrences in the block, linked by temporary */
static uint nocc;
static int *lastocc; /* by temporary: its last one, or -1 */
static int curpos;   /* the instruction being spilled around, or -1 */
static int blkloop;
static int *defloop; /* by temporary: the loop weight where it is made */

enum { Away = 64 };  /* how far off what the block does not touch is */

static void
addocc(Ref r, int pos, Fn *fn)
{
	if (rtype(r) == RMem) {
		addocc(fn->mem[r.val].base, pos, fn);
		addocc(fn->mem[r.val].index, pos, fn);
		return;
	}
	if (rtype(r) != RTmp || r.val < Tmp0)
		return;
	vgrow(&occ, ++nocc);
	occ[nocc-1] = (Occ){pos, lastocc[r.val]};
	lastocc[r.val] = nocc-1;
}

static void
fillocc(Fn *fn, Blk *b)
{
	Ins *i;
	int t;
	uint n;

	for (t=0; t<ntmp; t++)
		lastocc[t] = -1;
	nocc = 0;
	for (n=0; n<b->nins; n++) {
		i = &b->ins[n];
		addocc(i->arg[0], n, fn);
		addocc(i->arg[1], n, fn);
		addocc(i->to, n, fn);
	}
}

/* instructions the register is free for, over what that costs */
static double
worth(int t)
{
	int o;
	double c, d;

	if (t < Tmp0)
		return -1;
	while ((o = lastocc[t]) >= 0 && occ[o].pos > curpos)
		lastocc[t] = occ[o].prev;
	d = o >= 0 ? curpos - occ[o].pos : curpos + Away;
	c = 1;
	if (tmp[t].slot == -1) {
		/* the store runs where the value is made */
		c += defloop[t] < blkloop ? (double)defloop[t] / blkloop : 1;
	}
	return d / c;
}

static int
tcmp2(const void *pa, const void *pb)
{
	double a, b;

	a = worth(*(int *)pa);
	b = worth(*(int *)pb);
	return a < b ? -1 : a > b ? 1 : tcmp0(pa, pb);
}

static int
tcmp1(const void *pa, const void *pb)
{
	int c;

	c = bshas(fst, *(int *)pb) - bshas(fst, *(int *)pa);
	return c ? c : curpos >= 0 ? tcmp2(pa, pb) : tcmp0(pa, pb);
}

static Ref
slot(int t)
{
	int s;

	assert(t >= Tmp0 && "cannot spill register");
	s = tmp[t].slot;
	if (s == -1) {
		/* specific to NAlign == 3 */
		/* nice logic to pack stack slots
		 * on demand, there can be only
		 * one hole and slot4 points to it
		 *
		 * invariant: slot4 <= slot8
		 */
		if (isqtmp(&tmp[t])) {
			/* a whole SIMD register: 16 or 32 bytes at an 8-byte
			 * slot (unaligned vector moves) */
			int u = (int)sigil_unalias(tmp[t].sigil_ty)->size / 4;
			s = slot8;
			if (slot4 == slot8)
				slot4 += u;
			slot8 += u;
			markvslot(s + locs, u / 4);
		} else if (KWIDE(tmp[t].cls)) {
			s = slot8;
			if (slot4 == slot8)
				slot4 += 2;
			slot8 += 2;
		} else {
			s = slot4;
			if (slot4 == slot8) {
				slot8 += 2;
				slot4 += 1;
			} else
				slot4 = slot8;
		}
		s += locs;
		tmp[t].slot = s;
	}
	return SLOT(s);
}

/* restricts b to hold at most k
 * temporaries, preferring those
 * present in f (if given), then
 * those with the largest spill
 * cost
 */
static void
limit(BSet *b, int k, BSet *f)
{
	static int *tarr, maxt;
	int i, t, nt;

	nt = bscount(b);
	if (nt <= k)
		return;
	if (nt > maxt) {
		free(tarr);
		tarr = emalloc(nt * sizeof tarr[0]);
		maxt = nt;
	}
	for (i=0, t=0; bsiter(b, &t); t++) {
		bsclr(b, t);
		tarr[i++] = t;
	}
	if (nt > 1) {
		if (!f)
			qsort(tarr, nt, sizeof tarr[0],
				curpos >= 0 ? tcmp2 : tcmp0);
		else {
			fst = f;
			qsort(tarr, nt, sizeof tarr[0], tcmp1);
		}
	}
	for (i=0; i<k && i<nt; i++)
		bsset(b, tarr[i]);
	for (; i<nt; i++)
		slot(tarr[i]);
}

/* a zeroed bitset over ntmp in a buffer that lives across calls: the
 * per-call pool bitsets of limit2 and dopm used to pile up until the end
 * of the function, ntmp bits for every call instruction (gigabytes for a
 * large function full of wide-integer helper calls) */
typedef struct Scratch Scratch;
struct Scratch {
	bits *t;
	uint cap;
};

static void
bsscratch(BSet *bs, Scratch *s)
{
	uint n;

	n = (ntmp + NBit-1) / NBit;
	if (n > s->cap) {
		free(s->t);
		s->cap = n + n/2;
		s->t = emalloc(s->cap * sizeof s->t[0]);
	}
	bs->nt = n;
	bs->t = s->t;
	memset(bs->t, 0, n * sizeof bs->t[0]);
}

static Scratch limit2scr, dopmscr;

/* spills temporaries to fit the
 * target limits using the same
 * preferences as limit(); assumes
 * that k1 gprs and k2 fprs are
 * currently in use
 */
static void
limit2(BSet *b1, int k1, int k2, BSet *f)
{
	BSet b2[1];

	bsscratch(b2, &limit2scr);
	bscopy(b2, b1);
	bsinter(b1, mask[0]);
	bsinter(b2, mask[1]);
	limit(b1, T.ngpr - k1, f);
	limit(b2, T.nfpr - k2, f);
	bsunion(b1, b2);
}

static void
sethint(BSet *u, bits r)
{
	int t;

	for (t=Tmp0; bsiter(u, &t); t++)
		tmp[phicls(t, tmp)].hint.m |= r;
}

/* reloads temporaries in u that are
 * not in v from their slots
 */
static void
reloads(BSet *u, BSet *v)
{
	int t;

	for (t=Tmp0; bsiter(u, &t); t++)
		if (!bshas(v, t))
		{
			emit(isqtmp(&tmp[t]) ? Oqld : Oload, tmp[t].cls, TMP(t),
				slot(t), R);
			if (isqtmp(&tmp[t]))
				curi->sigil_ty = tmp[t].sigil_ty;
		}
}

static void
store(Ref r, int s)
{
	if (s != -1)
	{
		emit(isqtmp(&tmp[r.val]) ? Oqst : Ostorew + tmp[r.val].cls,
			0, R, r, SLOT(s));
		if (isqtmp(&tmp[r.val]))
			curi->sigil_ty = tmp[r.val].sigil_ty;
	}
}

static int
regcpy(Ins *i)
{
	return i->op == Ocopy && isreg(i->arg[0]);
}

static Ins *
dopm(Blk *b, Ins *i, BSet *v)
{
	int n, t;
	BSet u[1];
	Ins *i1;
	bits r;

	bsscratch(u, &dopmscr);
	/* consecutive copies from
	 * registers need to be handled
	 * as one large instruction
	 *
	 * fixme: there is an assumption
	 * that calls are always followed
	 * by copy instructions here, this
	 * might not be true if previous
	 * passes change
	 */
	i1 = ++i;
	do {
		i--;
		t = i->to.val;
		if (!req(i->to, R))
		if (bshas(v, t)) {
			bsclr(v, t);
			store(i->to, tmp[t].slot);
		}
		bsset(v, i->arg[0].val);
	} while (i != b->ins && regcpy(i-1));
	bscopy(u, v);
	if (i != b->ins && ((i-1)->op == Ocall || (i-1)->op == Osyscall)) {
		v->t[0] &= ~T.retregs((i-1)->arg[1], 0);
		limit2(v, T.nrsave[0], T.nrsave[1], 0);
		/* a SIMD register never survives a call in a register:
		 * AAPCS64 preserves only the low 64 bits of v8-v15 (and
		 * SysV no xmm register at all) */
		for (t=Tmp0; bsiter(v, &t); t++)
			if (isqtmp(&tmp[t]))
				bsclr(v, t);
		for (n=0, r=0; T.rsave[n]>=0; n++)
			r |= BIT(T.rsave[n]);
		v->t[0] |= T.argregs((i-1)->arg[1], 0);
	} else {
		limit2(v, 0, 0, 0);
		r = v->t[0];
	}
	sethint(v, r);
	reloads(u, v);
	do
		emiti(*--i1);
	while (i1 != i);
	return i;
}

static void
merge(BSet *u, Blk *bu, BSet *v, Blk *bv)
{
	int t;

	if (bu->loop <= bv->loop)
		bsunion(u, v);
	else
		for (t=0; bsiter(v, &t); t++)
			if (tmp[t].slot == -1)
				bsset(u, t);
}

/* What the loops around the block at hand hold in slots because they do not
 * use it: a loop inside one of them, with registers to spare, must not ask
 * for it back, or each turn of the outer loop reloads it on the way in.
 * Blocks come in decreasing id, so a loop is seen from its back edge
 * down to its header (lo). */
enum { MaxNest = 16 };
static struct {
	BSet s[1];
	uint lo;
} thru[MaxNest];
static int nthru;

/* A spilled value is stored where it is defined, though its slot may be read
 * on a rare path alone (a call in one arm of a loop's body). The store then
 * moves to a block that dominates every read, is in no deeper loop than the
 * definition, and has the value in a register on entry: every path to a read
 * runs it, and it runs no more often than the definition did. A slot is read
 * by instructions, and by the moves rega puts on an edge whose target wants
 * in a register what its source ends without. */
static void
sinkstores(Fn *fn)
{
	enum { None = -1, Many = -2 };
	struct Sink { Blk *def, *use; int ins; } *sk, *x;
	Blk *b, *c, *to, **sp;
	Phi *p;
	Ins *i, *ib;
	int *own, *add, t, k, any, s;
	uint n, nt;

	if (slot8 == 0 || optlevel < 2 || gflag || skip("sinkst"))
		return;
	filldom(fn);
	own = emalloc(slot8 * sizeof own[0]); /* slot -> tmp */
	sk = emalloc(ntmp * sizeof sk[0]);
	add = emalloc(ntmp * sizeof add[0]);  /* tmps stored at a block, linked */
	for (k=0; k<slot8; k++)
		own[k] = None;
	for (t=0; t<ntmp; t++) {
		sk[t] = (struct Sink){0, 0, None};
		if (t >= Tmp0 && tmp[t].slot >= locs)
			own[tmp[t].slot - locs] = t;
	}
#define USED(T, B) do { \
		x = &sk[T]; \
		c = B; \
		if (!x->use) \
			x->use = c; \
		while (x->use != c) \
			if (x->use->id > c->id) \
				x->use = x->use->idom; \
			else \
				c = c->idom; \
	} while (0)
	for (b=fn->start; b; b=b->link) {
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++) {
				if (rtype(i->arg[k]) != RSlot)
					continue;
				s = rsval(i->arg[k]) - locs;
				if (s < 0 || s >= slot8 || (t = own[s]) == None)
					continue;
				if (k == 1 && (isstore(i->op) || i->op == Oqst)
				&& req(i->arg[0], TMP(t))) {
					sk[t].ins = sk[t].ins == None ? i - b->ins : Many;
					sk[t].def = b;
				} else
					USED(t, b);
			}
		if (rtype(b->jmp.arg) == RSlot) {
			s = rsval(b->jmp.arg) - locs;
			if (s >= 0 && s < slot8 && own[s] != None)
				USED(own[s], b);
		}
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (rtype(p->arg[n]) == RTmp && p->arg[n].val >= Tmp0
				&& !bshas(p->blk[n]->out, p->arg[n].val))
					USED(p->arg[n].val, p->blk[n]);
		for (n=0; n<NSUCC(b); n++) {
			sp = SUCCP(b, n);
			if (*sp)
				for (t=Tmp0; bsiter((*sp)->in, &t); t++)
					if (!bshas(b->out, t))
						USED(t, b);
		}
	}
#undef USED
	any = 0;
	for (n=0; n<fn->nblk; n++)
		fn->rpo[n]->visit = None;
	for (t=Tmp0; t<ntmp; t++) {
		x = &sk[t];
		if (x->ins < 0 || !x->use)
			continue;
		to = 0;
		for (c=x->use; c && c != x->def; c=c->idom)
			if (c->loop <= x->def->loop && bshas(c->in, t)
			&& (!to || c->loop < to->loop))
				to = c;
		if (!c || !to)
			continue; /* (c: the definition dominates the reads) */
		x->def->ins[x->ins].op = Onop;
		add[t] = to->visit;
		to->visit = t;
		if (x->def->visit == None)
			x->def->visit = Many; /* to be rid of the nop */
		any = 1;
	}
	if (any) {
		ib = vnew(0, sizeof(Ins), PHeap);
		for (n=0; n<fn->nblk; n++) {
			b = fn->rpo[n];
			if (b->visit == None)
				continue;
			nt = 0;
			for (t=b->visit; t>=0; t=add[t]) {
				curi = &insb[NIns];
				store(TMP(t), tmp[t].slot);
				vgrow(&ib, ++nt);
				ib[nt-1] = *curi;
			}
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				if (i->op != Onop) {
					vgrow(&ib, ++nt);
					ib[nt-1] = *i;
				}
			idup(b, ib, nt);
		}
		vfree(ib);
	}
	free(own);
	free(sk);
	free(add);
}

/* spill code insertion
 * requires spill costs, rpo, liveness
 *
 * Note: this will replace liveness
 * information (in, out) with temporaries
 * that must be in registers at block
 * borders
 *
 * Be careful with:
 * - Ocopy instructions to ensure register
 *   constraints
 */
void
spill(Fn *fn)
{
	Blk *b, *s1, *s2, *hd, **bp;
	int j, l, t, k, near, lvarg[2];
	uint n;
	BSet u[1], v[1], w[1], d[1];
	Ins *i;
	Phi *p;
	Mem *m;
	bits r;

	tmp = fn->tmp;
	ntmp = fn->ntmp;
	near = optlevel >= 2 && !skip("spillnear");
	curpos = -1;
	if (near) {
		occ = vnew(0, sizeof occ[0], PHeap);
		lastocc = emalloc(ntmp * sizeof lastocc[0]);
		defloop = emalloc(ntmp * sizeof defloop[0]);
		memset(defloop, 0, ntmp * sizeof defloop[0]);
		for (b=fn->start; b; b=b->link) {
			for (p=b->phi; p; p=p->link)
				if (rtype(p->to) == RTmp)
					defloop[p->to.val] = b->loop;
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				if (rtype(i->to) == RTmp)
					defloop[i->to.val] = b->loop;
		}
	}
	bsinit(u, ntmp);
	bsinit(v, ntmp);
	bsinit(w, ntmp);
	bsinit(d, ntmp);
	nthru = 0;
	bsinit(mask[0], ntmp);
	bsinit(mask[1], ntmp);
	sfn = fn;
	locs = fn->slot;
	slot4 = 0;
	slot8 = 0;
	for (t=0; t<ntmp; t++) {
		k = 0;
		if (t >= T.fpr0 && t < T.fpr0 + T.nfpr)
			k = 1;
		if (t >= Tmp0)
			k = KBASE(tmp[t].cls);
		bsset(mask[k], t);
	}

	for (bp=&fn->rpo[fn->nblk]; bp!=fn->rpo;) {
		b = *--bp;
		/* invariant: all blocks with bigger rpo got
		 * their in,out updated. */

		while (nthru > 0 && b->id < thru[nthru-1].lo)
			nthru--;

		/* 1. find temporaries in registers at
		 * the end of the block (put them in v) */
		curi = 0;
		s1 = b->s1;
		s2 = b->s2;
		hd = 0;
		if (s1 && s1->id <= b->id)
			hd = s1;
		if (s2 && s2->id <= b->id)
		if (!hd || s2->id >= hd->id)
			hd = s2;
		for (k=0; k<b->nsw; k++)
			if (b->sw[k]->id <= b->id)
			if (!hd || b->sw[k]->id >= hd->id)
				hd = b->sw[k];
		if (hd) {
			/* back-edge */
			bszero(v);
			hd->gen->t[0] |= T.rglob; /* don't spill registers */
			for (k=0; k<2; k++) {
				n = k == 0 ? T.ngpr : T.nfpr;
				bscopy(u, b->out);
				bsinter(u, mask[k]);
				bscopy(w, u);
				bsinter(u, hd->gen);
				bsdiff(w, hd->gen);
				for (j=0; j<nthru; j++)
					bsdiff(w, thru[j].s);
				bscopy(d, w);
				if (bscount(u) < n) {
					j = bscount(w); /* live through */
					l = hd->nlive[k];
					limit(w, n - (l - j), 0);
					bsunion(u, w);
				} else
					limit(u, n, 0);
				bsunion(v, u);
				bsdiff(d, v);
				if (nthru < MaxNest && bscount(d) > 0
				&& !skip("loopthru")) {
					bsinit(thru[nthru].s, ntmp);
					bscopy(thru[nthru].s, d);
					thru[nthru++].lo = hd->id;
				}
			}
		} else if (s1) {
			/* avoid reloading temporaries
			 * in the middle of loops */
			bszero(v);
			liveon(w, b, s1);
			merge(v, b, w, s1);
			if (s2) {
				liveon(u, b, s2);
				merge(v, b, u, s2);
				bsinter(w, u);
			}
			for (k=0; k<b->nsw; k++) {
				liveon(u, b, b->sw[k]);
				merge(v, b, u, b->sw[k]);
				bsinter(w, u);
			}
			limit2(v, 0, 0, w);
		} else {
			bscopy(v, b->out);
			if (rtype(b->jmp.arg) == RCall)
				v->t[0] |= T.retregs(b->jmp.arg, 0);
		}
		if (rtype(b->jmp.arg) == RTmp) {
			t = b->jmp.arg.val;
			assert(KBASE(tmp[t].cls) == 0);
			bsset(v, t);
			limit2(v, 0, 0, NULL);
			if (!bshas(v, t))
				b->jmp.arg = slot(t);
		}
		if (b->nins && b->ins[b->nins-1].op == Oswitch
		&& rtype(b->ins[b->nins-1].arg[0]) == RTmp) {
			/* Oswitch jumps away: nothing placed after it runs.
			 * Its index takes its register at the block end, as a
			 * jump operand would, so reaching it (walking back)
			 * evicts nothing and adds no reload after it; values
			 * that no longer fit stay in their slots. */
			t = b->ins[b->nins-1].arg[0].val;
			bszero(w);
			bsset(w, t);
			bsset(v, t);
			limit2(v, 0, 0, w);
			assert(bshas(v, t));
		}
		for (t=Tmp0; bsiter(b->out, &t); t++)
			if (!bshas(v, t))
				slot(t);
		bscopy(b->out, v);

		/* 2. process the block instructions */
		curi = &insb[NIns];
		if (near) {
			fillocc(fn, b);
			blkloop = b->loop;
		}
		for (i=&b->ins[b->nins]; i!=b->ins;) {
			i--;
			curpos = near ? i - b->ins : -1;
			if (regcpy(i)) {
				i = dopm(b, i, v);
				continue;
			}
			bszero(w);
			if (!req(i->to, R)) {
				assert(rtype(i->to) == RTmp);
				t = i->to.val;
				if (bshas(v, t))
					bsclr(v, t);
				else {
					/* make sure we have a reg
					 * for the result */
					assert(t >= Tmp0 && "dead reg");
					bsset(v, t);
					bsset(w, t);
				}
			}
			j = T.memargs(i->op);
			for (n=0; n<2; n++)
				if (rtype(i->arg[n]) == RMem)
					j--;
			for (n=0; n<2; n++)
				switch (rtype(i->arg[n])) {
				case RMem:
					t = i->arg[n].val;
					m = &fn->mem[t];
					if (rtype(m->base) == RTmp) {
						bsset(v, m->base.val);
						bsset(w, m->base.val);
					}
					if (rtype(m->index) == RTmp) {
						bsset(v, m->index.val);
						bsset(w, m->index.val);
					}
					break;
				case RTmp:
					t = i->arg[n].val;
					lvarg[n] = bshas(v, t);
					bsset(v, t);
					if (j-- <= 0)
						bsset(w, t);
					break;
				}
			bscopy(u, v);
			limit2(v, 0, 0, w);
			for (n=0; n<2; n++)
				if (rtype(i->arg[n]) == RTmp) {
					t = i->arg[n].val;
					if (!bshas(v, t)) {
						/* do not reload if the
						 * argument is dead
						 */
						if (!lvarg[n])
							bsclr(u, t);
						i->arg[n] = slot(t);
					}
				}
			reloads(u, v);
			if (!req(i->to, R)) {
				t = i->to.val;
				store(i->to, tmp[t].slot);
				if (t >= Tmp0)
					/* in case i->to was a
					 * dead temporary */
					bsclr(v, t);
			}
			emiti(*i);
			r = v->t[0]; /* Tmp0 is NBit */
			if (r)
				sethint(v, r);
		}
		curpos = -1;
		if (b == fn->start)
			assert(v->t[0] == (T.rglob | fn->reg));
		else
			assert(v->t[0] == T.rglob);

		for (p=b->phi; p; p=p->link) {
			assert(rtype(p->to) == RTmp);
			t = p->to.val;
			if (bshas(v, t)) {
				bsclr(v, t);
				store(p->to, tmp[t].slot);
			} else if (bshas(b->in, t))
				/* only if the phi is live */
				p->to = slot(p->to.val);
		}
		bscopy(b->in, v);
		idup(b, curi, &insb[NIns]-curi);
	}

	if (near) {
		vfree(occ);
		free(lastocc);
		free(defloop);
	}
	sinkstores(fn);

	/* align the locals to a 16 byte boundary */
	/* specific to NAlign == 3 */
	slot8 += slot8 & 3;
	fn->slot += slot8;

	if (debug['S']) {
		fprintf(stderr, "\n> Block information:\n");
		for (b=fn->start; b; b=b->link) {
			fprintf(stderr, "\t%-10s (% 5d) ", b->name, b->loop);
			dumpts(b->out, fn->tmp, stderr);
		}
		fprintf(stderr, "\n> After spilling:\n");
		printfn(fn, stderr);
	}
}
