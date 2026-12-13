#include "all.h"

/* Counted loops that compute nothing the rest of the function needs go
 * away, after LLVM's IndVarSimplify (exit values, rewriteLoopExitValues)
 * and LoopDeletion (llvm-project/llvm/lib/Transforms/Scalar), cut down to
 * the loops sigcc emits: rotated, `if (c) do body while (c)`.
 *
 *   G:  jnz (cslt i0, n), P, X        the guard (or i0 < n constants)
 *   P:  ...  jmp H
 *   H:  i = phi P:i0, E:i1            x = phi P:x0, E:x1 ...
 *       ...
 *   E:  i1 = add i, 1 ... x1 = add x, s ...  jnz (cslt i1, n), H, X
 *
 * The body runs T = n - i0 times, so after the loop i1 is n and x1 is
 * x0 + T*s (s loop-invariant): uses outside the loop read those, made
 * in P. The guard's merge in X, phi G:x0, P:x0 + T*s, is x0 + T'*s with
 * T' = max(n - i0, 0), made in G. Then a loop with no stores, calls or
 * other effects, whose values nothing outside reads, is deleted: P jumps
 * to X. A counter stepping by one to an invariant bound reaches it, so
 * the loop ends. Repeated with licm between, a nest of such loops folds
 * from the inside out (Shootout nestedloop: x++ in six loops is n^6).
 * SIGIL_SKIP=loopdel. */

typedef struct {
	Fn *fn;
	uchar *in;
	Blk *h, *p, *e, *x, *g;
	Phi *iv;
	Ins *cmp;
	Ref i0, i1, n;
	int kc;         /* the counter's class */
	int first;      /* the body runs at least once */
} Loop;

static int
inloop(Loop *L, Ref r)
{
	return rtype(r) == RTmp && r.val >= Tmp0
		&& L->fn->tmp[r.val].bid != -1u && L->in[L->fn->tmp[r.val].bid];
}

static Ref
latch(Loop *L, Phi *p)
{
	return p->blk[0] == L->e ? p->arg[0] : p->arg[1];
}

static Ref
entry(Loop *L, Phi *p)
{
	return p->blk[0] == L->e ? p->arg[1] : p->arg[0];
}

static Ref
ins(Loop *L, Blk *b, int op, int k, Ref a0, Ref a1)
{
	Ins i = {.op = op, .cls = k, .to = newtmp("ld", k, L->fn),
		.arg = {a0, a1}};
	/* before the block's last instruction when that is the jump's
	 * condition (G), else at the end */
	addins(&b->ins, &b->nins, &i);
	L->fn->tmp[i.to.val].bid = b->id;
	L->fn->tmp[i.to.val].ndef = 1;
	return i.to;
}

/* the loop headed by h: its preheader P, one latch E that is also its
 * one exit (to X), and E's test i1 < n on a counter stepping by one */
static int
shape(Loop *L)
{
	Fn *fn = L->fn;
	Blk *h = L->h, *b, *e;
	Ins *c, *d;
	Phi *ph;
	uint k;
	int64_t one;

	if (h->npred != 2)
		return 0;
	L->p = L->in[h->pred[0]->id] ? h->pred[1] : h->pred[0];
	L->e = e = L->in[h->pred[0]->id] ? h->pred[0] : h->pred[1];
	if (L->in[L->p->id] || !L->in[e->id] || L->p->jmp.type != Jjmp
	|| L->p->s1 != h)
		return 0;
	if (e->jmp.type != Jjnz || e->s1 != h || L->in[e->s2->id])
		return 0;
	L->x = e->s2;
	/* no other exit */
	for (b=fn->start; b; b=b->link) {
		if (!L->in[b->id])
			continue;
		if (b->jmp.type == Jswitch || b->nsw)
			return 0;
		if (b != e && ((b->s1 && !L->in[b->s1->id])
		|| (b->s2 && !L->in[b->s2->id])))
			return 0;
		if (b->jmp.type != Jjmp && b->jmp.type != Jjnz)
			return 0;
	}
	if (rtype(e->jmp.arg) != RTmp)
		return 0;
	c = fn->tmp[e->jmp.arg.val].def;
	if (!c || fn->tmp[e->jmp.arg.val].bid != e->id
	|| (c->op != Ocsltl && c->op != Ocultl && c->op != Ocsltw
	    && c->op != Ocultw))
		return 0;
	L->cmp = c;
	L->n = c->arg[1];
	if (inloop(L, L->n))
		return 0;
	L->iv = 0;
	for (ph=h->phi; ph; ph=ph->link) {
		if (ph->narg != 2)
			return 0;
		if (req(latch(L, ph), c->arg[0]))
			L->iv = ph;
	}
	if (!L->iv)
		return 0;
	L->i1 = c->arg[0];
	L->i0 = entry(L, L->iv);
	L->kc = L->iv->cls;
	if (L->kc != (c->op == Ocsltl || c->op == Ocultl ? Kl : Kw))
		return 0;
	d = rtype(L->i1) == RTmp ? fn->tmp[L->i1.val].def : 0;
	if (!d || d->op != Oadd || !req(d->arg[0], L->iv->to)
	|| !isconbits(fn, d->arg[1], &one) || one != 1 || d->cls != L->kc)
		return 0;
	/* the first test holds */
	{
		int64_t ci, cn;
		Blk *g;
		Ins *gc;

		L->g = 0;
		L->first = isconbits(fn, L->i0, &ci) && isconbits(fn, L->n, &cn)
			&& (c->op == Ocsltl || c->op == Ocsltw
			    ? (L->kc == Kw ? (int32_t)ci < (int32_t)cn : ci < cn)
			    : (L->kc == Kw ? (uint32_t)ci < (uint32_t)cn
			       : (uint64_t)ci < (uint64_t)cn));
		g = L->p->npred == 1 ? L->p->pred[0] : 0;
		if (g && g->jmp.type == Jjnz && g->s1 == L->p && g->s2 == L->x
		&& rtype(g->jmp.arg) == RTmp
		&& fn->tmp[g->jmp.arg.val].bid == g->id
		&& (gc = fn->tmp[g->jmp.arg.val].def)
		&& first_test(fn, L->p, c->op, L->i0, L->n)) {
			L->first = 1;
			L->g = g;
		}
		/* or a test further up that holds wherever P runs (an outer
		 * loop's guard, when the inner ones were folded away) */
		if (!L->first && first_test(fn, L->p, c->op, L->i0, L->n))
			L->first = 1;
	}
	(void)k;
	return L->first;
}

/* replace every use outside the loop of r by v; 1 if any */
static int
reuse(Loop *L, Ref r, Ref v)
{
	Fn *fn = L->fn;
	Blk *b;
	Ins *i;
	Phi *p;
	uint n;
	int k, any = 0;

	for (b=fn->start; b; b=b->link) {
		if (L->in[b->id])
			continue;
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (req(p->arg[n], r)) {
					p->arg[n] = v;
					any = 1;
				}
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				if (req(i->arg[k], r)) {
					i->arg[k] = v;
					any = 1;
				}
		if (req(b->jmp.arg, r)) {
			b->jmp.arg = v;
			any = 1;
		}
	}
	return any;
}

static int
usedout(Loop *L, Ref r)
{
	Fn *fn = L->fn;
	Blk *b;
	Ins *i;
	Phi *p;
	uint n;

	for (b=fn->start; b; b=b->link) {
		if (L->in[b->id])
			continue;
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (req(p->arg[n], r))
					return 1;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (req(i->arg[0], r) || req(i->arg[1], r))
				return 1;
		if (req(b->jmp.arg, r))
			return 1;
	}
	return 0;
}

/* T, the trip count, in class k (made in P once) */
static Ref
trips(Loop *L, int k, Ref *tp)
{
	Ref t;

	if (!req(*tp, R))
		return *tp;
	t = ins(L, L->p, Osub, L->kc, L->n, L->i0);
	if (k == Kl && L->kc == Kw)
		t = ins(L, L->p, Oextuw, Kl, t, R);
	return *tp = t;
}

/* uses outside the loop read the values at its exit */
static int
exitvals(Loop *L)
{
	Fn *fn = L->fn;
	Phi *ph;
	Ins *d;
	Ref x1, s, t, xe, tw = R, tl = R;
	int any = 0, j;

	if (usedout(L, L->i1) && reuse(L, L->i1, L->n))
		any = 1;
	if (usedout(L, L->iv->to))
		any |= reuse(L, L->iv->to,
			ins(L, L->p, Osub, L->kc, L->n, getcon(1, fn)));
	for (ph=L->h->phi; ph; ph=ph->link) {
		if (ph == L->iv || (ph->cls != Kw && ph->cls != Kl))
			continue;
		x1 = latch(L, ph);
		if (!usedout(L, x1) && !usedout(L, ph->to))
			continue;
		d = rtype(x1) == RTmp ? fn->tmp[x1.val].def : 0;
		while (d && d->op == Ocopy && rtype(d->arg[0]) == RTmp)
			d = fn->tmp[d->arg[0].val].def;
		if (!d || d->op != Oadd || d->cls != ph->cls)
			continue;
		j = req(d->arg[0], ph->to) ? 1 : req(d->arg[1], ph->to) ? 0 : -1;
		if (j < 0)
			continue;
		s = d->arg[j];
		if (inloop(L, s) || (rtype(s) != RTmp && rtype(s) != RCon))
			continue;
		t = trips(L, ph->cls, ph->cls == Kl ? &tl : &tw);
		t = ins(L, L->p, Omul, ph->cls, t, s);
		xe = ins(L, L->p, Oadd, ph->cls, entry(L, ph), t);
		any |= reuse(L, x1, xe);
		if (usedout(L, ph->to))
			any |= reuse(L, ph->to, ins(L, L->p, Osub, ph->cls, xe, s));
	}
	return any;
}

/* a loop with no effect: no store, call or volatile access, nothing
 * read outside it */
static int
pure(Loop *L)
{
	Fn *fn = L->fn;
	Blk *b;
	Ins *i;
	Phi *p;

	for (b=fn->start; b; b=b->link) {
		if (!L->in[b->id])
			continue;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Onop || i->op == Odbgloc || isload(i->op))
				goto def;
			if (pinned(i))
				return 0;
		def:
			if (rtype(i->to) == RTmp && usedout(L, i->to))
				return 0;
		}
		for (p=b->phi; p; p=p->link)
			if (usedout(L, p->to))
				return 0;
	}
	return 1;
}

static int
delete(Loop *L)
{
	Phi *p;
	uint n;

	for (p=L->x->phi; p; p=p->link) {
		for (n=0; n<p->narg; n++)
			if (p->blk[n] == L->e)
				break;
		if (n == p->narg)
			return 0;
		if (inloop(L, p->arg[n]))
			return 0;
	}
	for (p=L->x->phi; p; p=p->link) {
		for (n=0; n<p->narg; n++)
			if (p->blk[n] == L->e)
				break;
		p->blk[n] = L->p;
	}
	L->p->s1 = L->x;
	return 1;
}

/* after delete(): X's phi G:x0, P:x0 + T*s is x0 + max(n - i0, 0)*s,
 * made in G, when n - i0 cannot overflow (the guard compared the 32-bit
 * values the 64-bit ones extend, or n and i0 are constants) */
static void
guardmerge(Loop *L)
{
	Fn *fn = L->fn;
	Phi *p, **pp;
	Ins *gc, *a, *m;
	Ref x0, xe, s, nl, d, mk, tg, v;
	uint n, ng, np;
	int j, k;

	if (!L->g || L->x->npred != 2 || L->kc != Kl)
		return;
	gc = fn->tmp[L->g->jmp.arg.val].def;
	if (gc->op != Ocsltw && gc->op != Ocultw)
		return;
	for (pp=&L->x->phi; (p=*pp);) {
		ng = p->blk[0] == L->g ? 0 : 1;
		np = 1 - ng;
		if (p->narg != 2 || p->blk[ng] != L->g || p->blk[np] != L->p
		|| (p->cls != Kw && p->cls != Kl)) {
			pp = &p->link;
			continue;
		}
		x0 = p->arg[ng];
		xe = p->arg[np];
		/* xe = add x0, (mul T, s) made by exitvals() in P */
		a = rtype(xe) == RTmp ? fn->tmp[xe.val].def : 0;
		if (!a || a->op != Oadd || !req(a->arg[0], x0)
		|| rtype(a->arg[1]) != RTmp) {
			pp = &p->link;
			continue;
		}
		m = fn->tmp[a->arg[1].val].def;
		if (!m || m->op != Omul) {
			pp = &p->link;
			continue;
		}
		s = m->arg[1];
		if (rtype(s) == RTmp && !dom(fn->rpo[fn->tmp[s.val].bid], L->g)) {
			pp = &p->link;
			continue;
		}
		if (rtype(x0) == RTmp && fn->tmp[x0.val].bid != -1u
		&& !dom(fn->rpo[fn->tmp[x0.val].bid], L->g)) {
			pp = &p->link;
			continue;
		}
		/* in G, before its test: max(n - i0, 0) */
		j = gc->op == Ocsltw ? Oextsw : Oextuw;
		{
			Ins tail = L->g->ins[L->g->nins - 1];
			int moved = req(tail.to, L->g->jmp.arg);
			if (moved)
				L->g->nins--;
			nl = ins(L, L->g, j, Kl, gc->arg[1], R);
			d = ins(L, L->g, Osub, Kl, nl, L->i0);
			mk = ins(L, L->g, Osar, Kl, d, getcon(63, fn));
			mk = ins(L, L->g, Oxor, Kl, mk, getcon(-1, fn));
			tg = ins(L, L->g, Oand, Kl, d, mk);
			tg = ins(L, L->g, Omul, p->cls, tg, s);
			v = ins(L, L->g, Oadd, p->cls, x0, tg);
			if (moved)
				addins(&L->g->ins, &L->g->nins, &tail);
		}
		k = 0;
		(void)n;
		(void)k;
		/* the phi's value is v everywhere */
		{
			Blk *b;
			Ins *i;
			Phi *q;
			uint t;
			for (b=fn->start; b; b=b->link) {
				for (q=b->phi; q; q=q->link)
					for (t=0; t<q->narg; t++)
						if (req(q->arg[t], p->to))
							q->arg[t] = v;
				for (i=b->ins; i<&b->ins[b->nins]; i++)
					for (t=0; t<2; t++)
						if (req(i->arg[t], p->to))
							i->arg[t] = v;
				if (req(b->jmp.arg, p->to))
					b->jmp.arg = v;
			}
		}
		*pp = p->link;
	}
}

static int
loopbody(Fn *fn, Blk *h, uchar *in, Blk **stack)
{
	Blk *b;
	uint k, sp;

	memset(in, 0, fn->nblk);
	sp = 0;
	for (k=0; k<h->npred; k++) {
		b = h->pred[k];
		if (dom(h, b) && !in[b->id]) {
			in[b->id] = 1;
			stack[sp++] = b;
		}
	}
	if (!sp)
		return 0;
	in[h->id] = 1;
	while (sp) {
		b = stack[--sp];
		if (b == h)
			continue;
		for (k=0; k<b->npred; k++)
			if (!in[b->pred[k]->id]) {
				in[b->pred[k]->id] = 1;
				stack[sp++] = b->pred[k];
			}
	}
	return 1;
}

int
loopdel(Fn *fn)
{
	Blk **stack;
	uchar *in;
	uint n;
	int any;

	in = emalloc(fn->nblk);
	stack = emalloc(fn->nblk * sizeof stack[0]);
	any = 0;
	/* innermost first; one change per call (the CFG is stale after) */
	for (n=fn->nblk; n-- > 0 && !any;) {
		Loop L = {.fn = fn, .in = in, .h = fn->rpo[n]};

		if (!loopbody(fn, L.h, in, stack) || !shape(&L))
			continue;
		if (exitvals(&L))
			any = 1;
		if (pure(&L) && delete(&L)) {
			guardmerge(&L);
			any = 1;
		}
	}
	free(in);
	free(stack);
	return any;
}

/* Heap objects nothing reads, after LLVM's dead store elimination of
 * memory that never escapes (isRemovableAlloc and the frees it finds):
 *
 *   p = call $malloc(n)           (a constant or variable size)
 *   store v, p + k ...            the stores write it
 *   call $memset(p, c, m)         so does memset, its value unused
 *   call $free(p)                 and free ends it
 *
 * with p (and pointers p + x made from it) used in nothing else: no
 * load, no other call, not stored, not compared, not returned. Then
 * nothing can observe the object, and the call, the stores, memset and
 * free all go (Shootout objinst makes and frees 70 million toggles;
 * Misc lowercase fills a buffer it never reads). malloc failing is not
 * observed either: its result is not tested. SIGIL_SKIP=heapelim. */

static int
callname(Fn *fn, Ins *i, char *nm)
{
	Con *c;

	if (i->op != Ocall || rtype(i->arg[0]) != RCon)
		return 0;
	c = &fn->con[i->arg[0].val];
	return c->type == CAddr && c->bits.i == 0 && strcmp(str(c->sym.id), nm) == 0;
}

/* the call that the arg at b->ins[k] belongs to, and its position *pos */
static Ins *
argcall(Blk *b, uint k, uint *pos)
{
	uint j;

	for (j=k; j<b->nins && isarg(b->ins[j].op); j++)
		;
	if (j == b->nins || b->ins[j].op != Ocall)
		return 0;
	*pos = k;
	while (*pos > 0 && isarg(b->ins[*pos - 1].op))
		(*pos)--;
	*pos = k - *pos;
	return &b->ins[j];
}

typedef struct {
	Ins **kill;     /* stores, derived pointers, calls to delete */
	uint nkill;
	Ref *set;       /* p and the pointers made from it */
	uint nset;
} Heap;

static int
inset(Heap *H, Ref r)
{
	uint k;

	for (k=0; k<H->nset; k++)
		if (req(H->set[k], r))
			return 1;
	return 0;
}

static void
kill(Heap *H, Ins *i)
{
	uint k;

	for (k=0; k<H->nkill; k++)
		if (H->kill[k] == i)
			return;
	vgrow(&H->kill, H->nkill + 1);
	H->kill[H->nkill++] = i;
}

/* the args and the call of the call at c, in block b */
static void
killcall(Heap *H, Blk *b, Ins *c)
{
	Ins *a;

	for (a=c; a>b->ins && isarg(a[-1].op); a--)
		kill(H, &a[-1]);
	kill(H, c);
}

static int
heapuses(Fn *fn, Heap *H, Ref r)
{
	Tmp *t = &fn->tmp[r.val];
	Use *u;
	Ins *i, *c;
	Blk *b;
	uint m, pos;

	for (u=t->use, m=0; m<t->nuse; m++, u++) {
		if (u->type != UIns)
			return 0;
		i = u->u.ins;
		b = fn->rpo[u->bid];
		if (isstore(i->op) && req(i->arg[1], r) && !req(i->arg[0], r)) {
			kill(H, i);
			continue;
		}
		if ((i->op == Ocopy || (i->op == Oadd && i->cls == Kl))
		&& rtype(i->to) == RTmp) {
			if (i->op == Oadd && req(i->arg[0], r) && req(i->arg[1], r))
				return 0;
			kill(H, i);
			if (!inset(H, i->to)) {
				vgrow(&H->set, H->nset + 1);
				H->set[H->nset++] = i->to;
				if (!heapuses(fn, H, i->to))
					return 0;
			}
			continue;
		}
		if (isarg(i->op) && (c = argcall(b, i - b->ins, &pos))) {
			if (callname(fn, c, "free") && pos == 0) {
				killcall(H, b, c);
				continue;
			}
			if (callname(fn, c, "memset") && pos == 0
			&& (req(c->to, R) || fn->tmp[c->to.val].nuse == 0)) {
				Ins *a = c - 3;
				if (a < b->ins || inset(H, a[1].arg[0])
				|| inset(H, a[2].arg[0]))
					return 0;
				killcall(H, b, c);
				continue;
			}
		}
		return 0;
	}
	return 1;
}

static int
heapelim(Fn *fn)
{
	Blk *b;
	Ins *i;
	Heap H;
	uint k;
	int any = 0;

	if (skip("heapelim"))
		return 0;
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (!callname(fn, i, "malloc") || rtype(i->to) != RTmp)
				continue;
			H.kill = vnew(0, sizeof H.kill[0], PHeap);
			H.set = vnew(0, sizeof H.set[0], PHeap);
			H.nkill = 0;
			H.nset = 1;
			H.set[0] = i->to;
			if (heapuses(fn, &H, i->to)) {
				killcall(&H, b, i);
				for (k=0; k<H.nkill; k++)
					*H.kill[k] = (Ins){.op = Onop};
				any = 1;
			}
			vfree(H.kill);
			vfree(H.set);
			if (any)
				break;
		}
	return any;
}

int
heapdel(Fn *fn)
{
	int any = 0;

	while (heapelim(fn)) {
		filluse(fn);
		any = 1;
	}
	return any;
}
