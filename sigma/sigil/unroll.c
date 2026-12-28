#include "all.h"

/* Full unrolling of counted loops that index a local array, after LLVM's
 * LoopUnrollPass (llvm-project/llvm/lib/Transforms/Scalar: a loop whose
 * trip count is a small constant becomes its copies when what that folds
 * pays for the size). What pays here is one thing: a stack slot indexed
 * only by such loops' counters is indexed only by constants once they are
 * gone, so sroa splits it and each element lives in a register.
 *
 *   for i in 0..5 { for j in i+1..5 { v[i] -= ...; v[j] += ... } }
 *
 * A loop is a candidate when it has one preheader edge, one latch and one
 * exit, taken by the header (test at the top) or the latch (at the
 * bottom), and running its test on constants ends after 0 .. MaxTrips
 * trips. The start and bound of a nested loop may depend on the counters
 * around it (j above): it is a candidate as long as they are, and becomes
 * a constant loop of its own in each copy of the outer body. Exits to
 * blocks that end in hlt (a bounds check's panic) do not count, and are
 * copied with the body.
 *
 * One call unrolls one loop, outermost first; the caller folds the copies
 * (gvn) and calls again. SIGIL_SKIP=unroll; SIGIL_UNROLL_DEBUG=1 prints
 * what it does. */

enum {
	MaxTrips = 16,
	MaxCost = 900,   /* instructions left after unrolling a whole nest */
	MaxSlot = 512,   /* bytes: sroa's MaxSlice of 8 */
	MaxDepth = 12,   /* of the expression tree under a test or an index */
};

typedef struct Loop Loop;
struct Loop {
	Blk *h, *e, *x, *ex; /* header, latch, exit target, exiting block */
	Blk *p;              /* the edge into the loop comes from here */
	uchar *in;           /* its blocks, and its own panic blocks */
	int parent;          /* the loop around it, or -1 */
	int cand;
	int dep;             /* its trips depend on the loop around it */
	int want;
};

typedef struct {
	Fn *fn;
	Loop *l;
	int nl;
	int *inner;          /* by block: its innermost loop, or -1 */
	int *phil;           /* by temporary: the loop it is a header phi of, or -1 */
	uchar *known;        /* by temporary: a header phi with a value now */
	int64_t *val;
} Un;

static int
ev(Un *U, Ref r, int64_t *v, int depth)
{
	Fn *fn = U->fn;
	Con a, b, c;
	Ins *i;

	if (isconbits(fn, r, v))
		return 1;
	if (rtype(r) != RTmp || r.val < Tmp0 || depth > MaxDepth)
		return 0;
	if (U->known[r.val]) {
		*v = U->val[r.val];
		return 1;
	}
	i = fn->tmp[r.val].def;
	if (!i || fn->tmp[r.val].ndef != 1 || KBASE(i->cls) || !req(i->to, r))
		return 0;
	if (i->op == Ocopy)
		return ev(U, i->arg[0], v, depth + 1);
	switch (i->op) {
	case Oadd: case Osub: case Omul: case Oshl: case Oand: case Oor:
	case Oxor: case Osar: case Oshr: case Oextsw: case Oextuw:
		break;
	default:
		if (INRANGE(i->op, Ocmpw, Ocmpl1))
			break;
		return 0;
	}
	memset(&a, 0, sizeof a);
	a.type = CBits;
	b = a;
	if (!ev(U, i->arg[0], &a.bits.i, depth + 1))
		return 0;
	if (!req(i->arg[1], R) && !ev(U, i->arg[1], &b.bits.i, depth + 1))
		return 0;
	memset(&c, 0, sizeof c);
	if (foldint(&c, i->op, i->cls == Kl, &a, &b) || c.type != CBits)
		return 0;
	*v = i->cls == Kw ? (int64_t)(int32_t)c.bits.i : c.bits.i;
	return 1;
}

/* the value of the header phi p coming from in (1) or outside the loop */
static Ref
from(Loop *L, Phi *p, int back)
{
	return (p->blk[0] == L->e) == back ? p->arg[0] : p->arg[1];
}

/* run the loop's test: its trips under the counters known now, or -1. With
 * cost, the instructions its copies come to: nested loops that are wanted
 * (or, before that is known, candidates) are counted unrolled too */
static int
run(Un *U, int n, int *cost)
{
	Fn *fn = U->fn;
	Loop *L = &U->l[n];
	Phi *p;
	Blk *b;
	Ins *i;
	int64_t v, nv[16];
	int ok[16], k, t, m, stay, np, c;

	np = 0;
	for (p=L->h->phi; p; p=p->link)
		if (++np > 16)
			return -1;
	for (k=0, p=L->h->phi; p; p=p->link, k++)
		ok[k] = !KBASE(p->cls) && ev(U, from(L, p, 0), &nv[k], 0);
	c = 0;
	for (t=0;; ) {
		for (k=0, p=L->h->phi; p; p=p->link, k++) {
			U->known[p->to.val] = ok[k];
			U->val[p->to.val] = nv[k];
		}
		if (!ev(U, L->ex->jmp.arg, &v, 0)) {
			t = -1;
			break;
		}
		if (L->ex->s1 == L->ex->s2) {
			t = -1;
			break;
		}
		stay = (L->ex->s1 == L->x) == ((int32_t)v == 0);
		if (L->ex == L->h && !stay)
			break;
		if (++t > MaxTrips) {
			t = -1;
			break;
		}
		for (b=fn->start; b && cost; b=b->link) {
			if (!L->in[b->id] || b->jmp.type == Jhlt)
				continue;
			m = U->inner[b->id];
			if (m == n)
				for (i=b->ins; i<&b->ins[b->nins]; i++) {
					if (i->op == Onop || i->op == Ocopy
					|| i->op == Odbgloc)
						continue;
					if (!req(i->to, R) && !KBASE(i->cls)
					&& ev(U, i->to, &v, 0))
						continue;
					c++;
				}
			else if (m >= 0 && U->l[m].h == b) {
				if (U->l[m].parent != n)
					continue;
				k = 0;
				if (U->l[m].want && run(U, m, &k) >= 0)
					c += k;
				else {
					/* left a loop: its blocks once */
					for (Blk *q=fn->start; q; q=q->link)
						if (U->l[m].in[q->id])
							c += q->nins;
				}
				/* the inner run cleared only its own phis */
			}
			if (c > MaxCost)
				break;
		}
		if (c > MaxCost)
			break;
		if (!stay)
			break;
		for (k=0, p=L->h->phi; p; p=p->link, k++)
			ok[k] = !KBASE(p->cls) && ev(U, from(L, p, 1), &nv[k], 0);
	}
	for (p=L->h->phi; p; p=p->link)
		U->known[p->to.val] = 0;
	if (cost)
		*cost = c;
	return t;
}

/* a block that only panics, reached from this loop alone */
static int
ownpanic(Loop *L, Blk *b)
{
	uint k;

	if (b->jmp.type != Jhlt)
		return 0;
	for (k=0; k<b->npred; k++)
		if (!L->in[b->pred[k]->id])
			return 0;
	return 1;
}

/* the loop headed by h, in L; 0 if it has none of the shape above */
static int
shape(Un *U, Loop *L, Blk **stack)
{
	Fn *fn = U->fn;
	Blk *b, *s, *h = L->h;
	Phi *p;
	Ins *i;
	uint k, sp;

	if (h->npred != 2 || h == fn->start)
		return 0;
	k = dom(h, h->pred[1]);
	if (dom(h, h->pred[0]) == (int)k)
		return 0;
	L->e = h->pred[k];
	L->p = h->pred[!k];
	L->in = emalloc(fn->nblk);
	memset(L->in, 0, fn->nblk);
	L->in[h->id] = 1;
	sp = 0;
	if (L->e != h) {
		L->in[L->e->id] = 1;
		stack[sp++] = L->e;
	}
	while (sp) {
		b = stack[--sp];
		for (k=0; k<b->npred; k++)
			if (!L->in[b->pred[k]->id]) {
				L->in[b->pred[k]->id] = 1;
				stack[sp++] = b->pred[k];
			}
	}
	for (p=h->phi; p; p=p->link)
		if (p->narg != 2)
			return 0;
	for (b=fn->start; b; b=b->link)
		if (!L->in[b->id] && ownpanic(L, b))
			L->in[b->id] = 2;
	L->x = L->ex = 0;
	for (b=fn->start; b; b=b->link) {
		if (!L->in[b->id])
			continue;
		if (b->jmp.type != Jjmp && b->jmp.type != Jjnz
		&& b->jmp.type != Jhlt)
			return 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (isalloc(i->op) || i->op == Osalloc || isreg(i->to))
				return 0;
		for (k=0; k<2; k++) {
			s = k ? b->s2 : b->s1;
			if (!s || L->in[s->id])
				continue;
			if (s->jmp.type == Jhlt)
				continue; /* a shared panic: its phis grow */
			if (L->x || (b != h && b != L->e)
			|| b->jmp.type != Jjnz)
				return 0;
			L->x = s;
			L->ex = b;
		}
	}
	return L->x != 0;
}

/* r is made of constants and candidates' counters; their loops into set */
static int
counters(Un *U, Ref r, uchar *set, int depth)
{
	Fn *fn = U->fn;
	int64_t v;
	Ins *i;
	int n;

	if (isconbits(fn, r, &v))
		return 1;
	if (rtype(r) != RTmp || r.val < Tmp0 || depth > MaxDepth)
		return 0;
	n = U->phil[r.val];
	if (n >= 0) {
		if (!U->l[n].cand)
			return 0;
		/* a phi that is no counter (its start or step is not
		 * known) does not fold */
		Phi *p;
		for (p=U->l[n].h->phi; !req(p->to, r); p=p->link)
			;
		Ref s = from(&U->l[n], p, 1);
		i = rtype(s) == RTmp ? fn->tmp[s.val].def : 0;
		while (i && i->op == Ocopy && rtype(i->arg[0]) == RTmp)
			i = fn->tmp[i->arg[0].val].def;
		if (!i || i->op != Oadd || !req(i->arg[0], r)
		|| !isconbits(fn, i->arg[1], &v))
			return 0;
		set[n] = 1;
		return counters(U, from(&U->l[n], p, 0), set, depth + 1);
	}
	i = fn->tmp[r.val].def;
	if (!i || fn->tmp[r.val].ndef != 1)
		return 0;
	switch (i->op) {
	case Ocopy: case Oextsw: case Oextuw:
		return counters(U, i->arg[0], set, depth + 1);
	case Oadd: case Osub: case Omul: case Oshl:
		return counters(U, i->arg[0], set, depth + 1)
			&& counters(U, i->arg[1], set, depth + 1);
	}
	return 0;
}

/* every use of the slot is a load or store at a constant or a counter's
 * offset: 1, with the loops counted by in set */
static int
slotok(Un *U, Ins *a, uchar *set)
{
	Fn *fn = U->fn;
	Ref der[256];
	Tmp *t;
	Use *u;
	Ins *i;
	int64_t v;
	int k, n, j, any;

	if (!isconbits(fn, a->arg[0], &v) || v <= 0 || v > MaxSlot)
		return 0;
	n = 0;
	any = 0;
	der[n++] = a->to;
	for (k=0; k<n; k++) {
		t = &fn->tmp[der[k].val];
		if (t->ndef != 1)
			return 0;
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type != UIns)
				return 0;
			i = u->u.ins;
			if (isload(i->op))
				continue;
			if (isstore(i->op) && !req(i->arg[0], der[k]))
				continue;
			if (i->cls != Kl || (i->op != Ocopy && i->op != Oadd))
				return 0;
			if (i->op == Oadd) {
				j = req(i->arg[0], der[k]);
				if (req(i->arg[j], der[k])
				|| !counters(U, i->arg[j], set, 0))
					return 0;
				if (!isconbits(fn, i->arg[j], &v))
					any = 1;
			}
			if (n == 256)
				return 0;
			der[n++] = i->to;
		}
	}
	return any;
}

/* the slots that split decide which loops go */
static void
wanted(Un *U)
{
	Fn *fn = U->fn;
	uchar *set;
	Ins *i;
	int n, m;

	set = emalloc(U->nl);
	for (n=0; n<U->nl; n++)
		U->l[n].want = 0;
	for (i=fn->start->ins; i<&fn->start->ins[fn->start->nins]; i++) {
		if (!isalloc(i->op))
			continue;
		memset(set, 0, U->nl);
		if (!slotok(U, i, set))
			continue;
		for (n=0; n<U->nl; n++)
			for (m=set[n] ? n : -1; m >= 0; m = U->l[m].dep ? U->l[m].parent : -1)
				U->l[m].want = 1;
	}
	free(set);
}

static Ref
mapped(Ref *map, uint nt, Ref r)
{
	if (rtype(r) == RTmp && r.val < nt)
		return map[r.val];
	return r;
}

static void
unrollloop(Un *U, Loop *L, int trips)
{
	Fn *fn = U->fn;
	Blk *b, *c, *last, *s, **bm, *lastex, *entry, *preve;
	Phi *p, *q, **pp;
	Ins *i;
	Ref *map, *old, *swap, r;
	uint nt, nb, k, m;
	int n, copies, top;
	static uint serial;

	nt = fn->ntmp;
	nb = fn->nblk;
	top = L->ex == L->h;
	copies = trips + top; /* the last one runs the header alone */
	map = emalloc(nt * sizeof map[0]);
	old = emalloc(nt * sizeof old[0]);
	bm = emalloc(nb * sizeof bm[0]);
	for (k=0; k<nt; k++)
		map[k] = TMP(k);
	for (last=fn->start; last->link; last=last->link)
		;
	preve = 0;
	entry = 0;
	lastex = L->ex;
	serial++;
	for (n=1; n<copies; n++) {
		int honly = top && n == copies - 1;

		swap = old;
		old = map;
		map = swap;
		for (k=0; k<nt; k++)
			map[k] = TMP(k);
		for (b=fn->start; b && b->id < nb; b=b->link) {
			if (!L->in[b->id] || (honly && b != L->h))
				continue;
			c = newblk();
			c->id = -1u;
			c->name = strf(PFn, "un%u.%d.%s", serial, n,
				b->name ? b->name : "");
			bm[b->id] = c;
			for (p=b->phi; p; p=p->link) {
				if (b == L->h) {
					map[p->to.val] = mapped(old, nt, from(L, p, 1));
					continue;
				}
				r = newtmp("un", p->cls, fn);
				fn->tmp[r.val].sigil_ty = fn->tmp[p->to.val].sigil_ty;
				fn->tmp[r.val].width = fn->tmp[p->to.val].width;
				map[p->to.val] = r;
			}
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (rtype(i->to) != RTmp)
					continue;
				r = newtmp("un", fn->tmp[i->to.val].cls, fn);
				fn->tmp[r.val].sigil_ty = fn->tmp[i->to.val].sigil_ty;
				fn->tmp[r.val].width = fn->tmp[i->to.val].width;
				map[i->to.val] = r;
			}
		}
		/* fn->start's list grows only once the copies are filled */
		for (b=fn->start; b; b=b->link) {
			if (b->id >= nb || !L->in[b->id] || (honly && b != L->h))
				continue;
			c = bm[b->id];
			idup(c, b->ins, b->nins);
			for (i=c->ins; i<&c->ins[c->nins]; i++) {
				i->to = mapped(map, nt, i->to);
				i->arg[0] = mapped(map, nt, i->arg[0]);
				i->arg[1] = mapped(map, nt, i->arg[1]);
			}
			pp = &c->phi;
			for (p=b->phi; p && b != L->h; p=p->link) {
				q = alloc(sizeof *q);
				*q = *p;
				q->link = 0;
				q->to = map[p->to.val];
				q->arg = vnew(p->narg, sizeof q->arg[0], PFn);
				q->blk = vnew(p->narg, sizeof q->blk[0], PFn);
				for (k=0; k<p->narg; k++) {
					q->arg[k] = mapped(map, nt, p->arg[k]);
					q->blk[k] = bm[p->blk[k]->id];
				}
				*pp = q;
				pp = &q->link;
			}
			c->jmp = b->jmp;
			c->jmp.arg = mapped(map, nt, b->jmp.arg);
			for (m=0; m<2; m++) {
				s = m ? b->s2 : b->s1;
				if (s && s != L->h && s != L->x && L->in[s->id]) {
					if (!honly)
						s = bm[s->id];
				} else if (s && s != L->h && s != L->x) {
					/* a panic block shared with others */
					if (!(m && b->s1 == b->s2))
					for (p=s->phi; p; p=p->link) {
						k = p->narg;
						for (uint a=0; a<k; a++)
							if (p->blk[a] == b) {
								vgrow(&p->arg, p->narg + 1);
								vgrow(&p->blk, p->narg + 1);
								p->arg[p->narg] = mapped(map, nt, p->arg[a]);
								p->blk[p->narg++] = c;
								break;
							}
					}
				}
				if (m)
					c->s2 = s;
				else
					c->s1 = s;
			}
			if (b == L->ex) {
				/* the test is known: on, or out */
				c->jmp.type = Jjmp;
				c->jmp.arg = R;
				if (n == copies - 1)
					c->s1 = L->x;
				else if (c->s1 == L->x)
					c->s1 = c->s2;
				c->s2 = 0;
				lastex = c;
			}
		}
		/* the copy before goes on to this one */
		if (n == 1)
			entry = bm[L->h->id];
		else {
			if (preve->s1 == L->h)
				preve->s1 = bm[L->h->id];
			if (preve->s2 == L->h)
				preve->s2 = bm[L->h->id];
		}
		if (!honly)
			preve = bm[L->e->id];
		for (b=fn->start; b; b=b->link)
			if (b->id < nb && L->in[b->id] && (!honly || b == L->h)) {
				last->link = bm[b->id];
				last = last->link;
				last->link = 0;
				fn->nblk++;
			}
	}

	/* outside, the loop's values are those of the last copy */
	for (b=fn->start; b; b=b->link) {
		if (b->id >= nb || L->in[b->id])
			continue;
		for (p=b->phi; p; p=p->link)
			for (k=0; k<p->narg; k++) {
				c = p->blk[k];
				if (c->id >= nb)
					continue;
				if (L->in[c->id]) {
					if (b != L->x)
						continue;
					p->blk[k] = lastex;
				}
				p->arg[k] = mapped(map, nt, p->arg[k]);
			}
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				i->arg[k] = mapped(map, nt, i->arg[k]);
		b->jmp.arg = mapped(map, nt, b->jmp.arg);
	}

	/* the loop itself is the first copy */
	i = vnew(0, sizeof(Ins), PFn);
	k = 0;
	for (p=L->h->phi; p; p=p->link) {
		Ins cp;
		memset(&cp, 0, sizeof cp);
		cp.op = Ocopy;
		cp.cls = p->cls;
		cp.to = p->to;
		cp.arg[0] = from(L, p, 0);
		cp.sigil_ty = p->sigil_ty;
		addins(&i, &k, &cp);
	}
	L->h->phi = 0;
	for (m=0; m<L->h->nins; m++)
		addins(&i, &k, &L->h->ins[m]);
	idup(L->h, i, k);
	if (copies > 1) {
		if (L->e->s1 == L->h)
			L->e->s1 = entry;
		if (L->e->s2 == L->h)
			L->e->s2 = entry;
	}
	b = L->ex;
	b->jmp.type = Jjmp;
	b->jmp.arg = R;
	if (copies == 1)
		b->s1 = L->x;
	else if (b->s1 == L->x)
		b->s1 = b->s2;
	b->s2 = 0;
	free(map);
	free(old);
	free(bm);
}

/* requires cfg, dominators and use info; 1 if a loop went, and then none
 * of them holds */
int
unroll(Fn *fn)
{
	Un U = {.fn = fn};
	Blk **stack, *b;
	Phi *p;
	Loop L;
	uint k;
	int n, m, c, t, chg, r, sz, best, dbg;

	for (k=0; k<fn->start->nins; k++)
		if (isalloc(fn->start->ins[k].op))
			break;
	if (k == fn->start->nins)
		return 0;
	dbg = getenv("SIGIL_UNROLL_DEBUG") != 0;
	r = 0;
	stack = emalloc(fn->nblk * sizeof stack[0]);
	U.inner = emalloc(fn->nblk * sizeof U.inner[0]);
	U.phil = emalloc(fn->ntmp * sizeof U.phil[0]);
	U.known = emalloc(fn->ntmp);
	U.val = emalloc(fn->ntmp * sizeof U.val[0]);
	memset(U.known, 0, fn->ntmp);
	for (k=0; k<fn->ntmp; k++)
		U.phil[k] = -1;
	for (k=0; k<fn->nblk; k++)
		U.inner[k] = -1;
	U.l = vnew(0, sizeof U.l[0], PHeap);
	/* in rpo a loop's header comes after those of the loops around it */
	for (k=0; k<fn->nblk; k++) {
		b = fn->rpo[k];
		for (m=0; m<(int)b->npred; m++)
			if (dom(b, b->pred[m]))
				break;
		if (m == (int)b->npred)
			continue;
		memset(&L, 0, sizeof L);
		L.h = b;
		L.parent = U.inner[b->id];
		L.cand = shape(&U, &L, stack);
		if (!L.cand) {
			/* its blocks still belong to no loop around it */
			free(L.in);
			L.in = emalloc(fn->nblk);
			memset(L.in, 0, fn->nblk);
			for (m=0; m<(int)fn->nblk; m++)
				if (dom(b, fn->rpo[m]) && reaches(fn, fn->rpo[m], b))
					L.in[m] = 1;
		}
		vgrow(&U.l, U.nl + 1);
		U.l[U.nl] = L;
		for (m=0; m<(int)fn->nblk; m++)
			if (L.in[m])
				U.inner[m] = U.nl;
		if (L.cand)
			for (p=b->phi; p; p=p->link)
				U.phil[p->to.val] = U.nl;
		U.nl++;
	}
	/* trips known alone, or with the first values of the loops around */
	for (n=0; n<U.nl; n++) {
		if (!U.l[n].cand)
			continue;
		if (run(&U, n, 0) >= 0)
			continue;
		m = U.l[n].parent;
		U.l[n].dep = 1;
		U.l[n].cand = 0;
		if (m < 0 || !U.l[m].cand)
			continue;
		uchar *set = emalloc(U.nl);
		memset(set, 0, U.nl);
		U.l[n].cand = 1;
		Ins *d = rtype(U.l[n].ex->jmp.arg) == RTmp
			? fn->tmp[U.l[n].ex->jmp.arg.val].def : 0;
		if (!d || !counters(&U, d->arg[0], set, 0)
		|| !counters(&U, d->arg[1], set, 0))
			U.l[n].cand = 0;
		free(set);
	}
	do {
		chg = 0;
		wanted(&U);
		for (n=0; n<U.nl; n++) {
			m = U.l[n].parent;
			if (!U.l[n].want || U.l[n].dep)
				continue;
			c = 0;
			t = run(&U, n, &c);
			if (t < 0 || c > MaxCost) {
				if (dbg)
					fprintf(stderr, "unroll: %s @%s: %d trips, cost %d: no\n",
						fn->name, U.l[n].h->name, t, c);
				U.l[n].cand = 0;
				for (m=n+1; m<U.nl; m++)
					if (U.l[m].dep && U.l[m].parent >= 0
					&& !U.l[U.l[m].parent].cand)
						U.l[m].cand = 0;
				chg = 1;
			}
		}
	} while (chg);
	best = -1;
	sz = 0;
	for (n=0; n<U.nl && best<0; n++)
		if (U.l[n].want && !U.l[n].dep)
			best = n;
	if (best >= 0) {
		t = run(&U, best, &sz);
		if (dbg)
			fprintf(stderr, "unroll: %s @%s: %d trips, cost %d\n",
				fn->name, U.l[best].h->name, t, sz);
		unrollloop(&U, &U.l[best], t);
		r = 1;
	}
	for (n=0; n<U.nl; n++)
		free(U.l[n].in);
	vfree(U.l);
	free(U.inner);
	free(U.phil);
	free(U.known);
	free(U.val);
	free(stack);
	return r;
}
