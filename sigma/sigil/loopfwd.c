#include "all.h"

/* Store-to-load forwarding from one iteration to a later one, after LLVM's
 * LoopLoadElimination (llvm-project/llvm/lib/Transforms/Scalar/
 * LoopLoadElimination.cpp) and GCC's predictive commoning, cut down to
 * single-block loops:
 *
 *     @pre                              @pre
 *                                         %v0 = load a + 4*(1 - 1)
 *     @loop                        ->   @loop
 *       %i = phi 1, %i1                   %i = phi 1, %i1
 *                                         %v = phi %v0, %x
 *       %v = load a + 4*i - 4
 *       store %x, a + 4*i                 store %x, a + 4*i
 *
 * The load would wait for the store of the iteration before it. A fixed
 * address (c[i][j] += ... over k) is the same thing with no advance.
 *
 * Addresses are sums: invariant terms, one phi of the loop that advances by
 * a constant, and a constant. A load whose address is the one a store had D
 * iterations ago reads that store's value, if no store between the two may
 * touch it: one off the same terms is decided by its distance, any other by
 * its object (sigil's alias() compares two addresses of one moment, which
 * says nothing about two iterations).
 *
 * The first D iterations read what memory held before the loop. Iteration
 * one always runs the load itself; for D > 1 the next addresses are only
 * read ahead when iteration one reads them too (a[i-1] next to a[i-2]). */

enum { NT = 6, NAcc = 48, NDist = 3, NPhi = 4, NDeep = 10 };

typedef struct {
	Ref r;
	int64_t c;
} Trm;

typedef struct {
	Trm t[NT];      /* invariant terms, sorted */
	int n;
	Phi *iv;        /* the changing term, or 0 */
	int64_t c;      /* its coefficient */
	int64_t k;
	int ok;
} Adr;

typedef struct {
	Ins *i;
	Adr a;
	int sz;
	int st;
} Mac;

typedef struct {
	Fn *fn;
	Blk *b;
	Blk *pre;
} Lp;

static int64_t
wadd(int64_t a, int64_t b)
{
	return (int64_t)((uint64_t)a + (uint64_t)b);
}

static int64_t
wmul(int64_t a, int64_t b)
{
	return (int64_t)((uint64_t)a * (uint64_t)b);
}

static void
addterm(Adr *a, Ref r, int64_t c)
{
	int k;

	for (k=0; k<a->n; k++)
		if (req(a->t[k].r, r)) {
			a->t[k].c = wadd(a->t[k].c, c);
			return;
		}
	if (a->n == NT)
		a->ok = 0;
	else
		a->t[a->n++] = (Trm){r, c};
}

static void
sum(Lp *l, Adr *a, Ref r, int64_t c, int deep)
{
	Fn *fn = l->fn;
	Ins *d;
	Phi *p;
	int64_t v;

	if (!a->ok)
		return;
	if (rtype(r) == RCon) {
		if (isconbits(fn, r, &v))
			a->k = wadd(a->k, wmul(c, v));
		else if (fn->con[r.val].type == CAddr)
			addterm(a, r, c);
		else
			a->ok = 0;
		return;
	}
	if (rtype(r) != RTmp || r.val < Tmp0 || fn->tmp[r.val].ndef != 1
	|| deep == NDeep) {
		a->ok = 0;
		return;
	}
	d = fn->tmp[r.val].def;
	if (fn->tmp[r.val].bid != l->b->id) {
		/* made outside: one value all through. Look through copies and
		 * sums (gcm sinks one sum to each use) for the object it
		 * points into */
		if (d && d->cls == Kl && d->op == Ocopy
		&& (rtype(d->arg[0]) == RCon || rtype(d->arg[0]) == RTmp))
			sum(l, a, d->arg[0], c, deep+1);
		else if (d && d->cls == Kl && d->op == Oadd
		&& isconbits(fn, d->arg[1], &v)) {
			a->k = wadd(a->k, wmul(c, v));
			sum(l, a, d->arg[0], c, deep+1);
		} else if (d && d->cls == Kl && d->op == Oadd) {
			sum(l, a, d->arg[0], c, deep+1);
			sum(l, a, d->arg[1], c, deep+1);
		} else
			addterm(a, r, c);
		return;
	}
	if (!d) {
		for (p=l->b->phi; p; p=p->link)
			if (req(p->to, r))
				break;
		if (!p || p->cls != Kl || (a->iv && a->iv != p)) {
			a->ok = 0;
			return;
		}
		a->iv = p;
		a->c = wadd(a->c, c);
		return;
	}
	if (d->cls != Kl) {
		a->ok = 0;
		return;
	}
	switch (d->op) {
	case Ocopy:
		sum(l, a, d->arg[0], c, deep+1);
		return;
	case Oadd:
		sum(l, a, d->arg[0], c, deep+1);
		sum(l, a, d->arg[1], c, deep+1);
		return;
	case Osub:
		sum(l, a, d->arg[0], c, deep+1);
		sum(l, a, d->arg[1], wmul(c, -1), deep+1);
		return;
	case Oshl:
		if (!isconbits(fn, d->arg[1], &v) || v < 0 || v > 62)
			break;
		sum(l, a, d->arg[0], wmul(c, (int64_t)1 << v), deep+1);
		return;
	case Omul:
		if (!isconbits(fn, d->arg[1], &v))
			break;
		sum(l, a, d->arg[0], wmul(c, v), deep+1);
		return;
	}
	a->ok = 0;
}

static int
bytrm(const void *a, const void *b)
{
	const Trm *x = a, *y = b;

	if (x->r.type != y->r.type)
		return x->r.type < y->r.type ? -1 : 1;
	return x->r.val < y->r.val ? -1 : x->r.val > y->r.val;
}

static void
address(Lp *l, Adr *a, Ref r)
{
	int k, n;

	memset(a, 0, sizeof *a);
	a->ok = 1;
	sum(l, a, r, 1, 0);
	for (k=n=0; k<a->n; k++)
		if (a->t[k].c)
			a->t[n++] = a->t[k];
	a->n = n;
	if (a->iv && !a->c)
		a->iv = 0;
	qsort(a->t, a->n, sizeof a->t[0], bytrm);
}

/* equal but for the constant */
static int
sameadr(Adr *a, Adr *b)
{
	int k;

	if (!a->ok || !b->ok || a->iv != b->iv || a->n != b->n || a->c != b->c)
		return 0;
	for (k=0; k<a->n; k++)
		if (a->t[k].c != b->t[k].c || !req(a->t[k].r, b->t[k].r))
			return 0;
	return 1;
}

static uint
latcharg(Phi *p, Blk *b)
{
	return p->blk[0] == b ? 0 : 1;
}

/* how far iv goes per iteration */
static int
ivstep(Lp *l, Phi *iv, int64_t *s)
{
	Adr a;

	address(l, &a, iv->arg[latcharg(iv, l->b)]);
	*s = a.k;
	return a.ok && a.iv == iv && a.c == 1 && a.n == 0;
}

/* the one global an address is an index into, or 0. Any other term has to
 * look like an index: scaled, or made by a multiply, shift or extension.
 * (q - a added to a is an address in q) */
static Con *
global(Fn *fn, Adr *a)
{
	Con *c, *g;
	Ins *d;
	int k;

	if (!a->ok)
		return 0;
	g = 0;
	for (k=0; k<a->n; k++) {
		if (rtype(a->t[k].r) == RCon) {
			c = &fn->con[a->t[k].r.val];
			if (g || a->t[k].c != 1 || !datsize(c->sym.id))
				return 0;
			g = c;
			continue;
		}
		if (a->t[k].c != 1 && a->t[k].c != -1)
			continue;
		d = fn->tmp[a->t[k].r.val].def;
		if (!d || (d->op != Omul && d->op != Oshl && !isext(d->op)))
			return 0;
	}
	if (a->iv && KBASE(a->iv->cls) == 0 && (a->c == 1 || a->c == -1)) {
		/* a byte index and a pointer look alike: the index starts
		 * from a constant */
		for (k=0; k<2; k++)
			if (rtype(a->iv->arg[k]) == RCon
			&& fn->con[a->iv->arg[k].val].type == CBits)
				break;
		if (k == 2)
			return 0;
	}
	return g;
}

/* may the two accesses never touch, whatever iteration each is from? */
static int
apart(Fn *fn, Mac *x, Mac *y)
{
	Alias p, q;
	Con *g, *h;
	int s, t;

	s = acctype(x->i);
	t = acctype(y->i);
	if (s && t && s != t)
		return 1;
	/* C: an index into one object never reaches another */
	if (strict_aliasing
	&& (g = global(fn, &x->a)) && (h = global(fn, &y->a))
	&& !symeq(g->sym, h->sym))
		return 1;
	getalias(&p, x->i->arg[x->st], fn);
	getalias(&q, y->i->arg[y->st], fn);
	if (p.type == AGrp && q.type == AGrp)
		return p.u.grp != q.u.grp;
	if (astack(p.type) && astack(q.type))
		return p.base != q.base;
	return (p.type == ALoc && !astack(q.type))
		|| (q.type == ALoc && !astack(p.type));
}

/* does a store of sz bytes, off bytes past the load's address, miss it? */
static int
missed(int64_t off, int sz, int lsz)
{
	return off >= lsz || off <= -sz;
}

/* nothing from the store m[x] to the load m[l], d iterations later, may
 * write what the load reads */
static int
clear(Fn *fn, Mac *m, int n, int x, int l, int d, int64_t adv)
{
	int w, t;

	for (w=0; w<n; w++) {
		if (!m[w].st)
			continue;
		if (!sameadr(&m[w].a, &m[l].a)) {
			if (!apart(fn, &m[w], &m[l]))
				return 0;
			continue;
		}
		for (t=0; t<=d; t++) {
			if ((t == 0 && w <= x) || (t == d && w >= l))
				continue;
			/* the load is d - t iterations after this run of w */
			if (!missed(wadd(m[w].a.k, wadd(-m[l].a.k, wmul(t-d, adv))),
			m[w].sz, m[l].sz))
				return 0;
		}
	}
	return 1;
}

static Ref
emitpre(Lp *l, int op, int cls, Ref a, Ref b)
{
	Ref t;

	t = newtmp("lfw", cls, l->fn);
	addins(&l->pre->ins, &l->pre->nins,
		&(Ins){.op = op, .cls = cls, .to = t, .arg = {a, b}});
	return t;
}

/* load i's value at address a, fwd iterations in, before the loop */
static Ref
before(Lp *l, Ins *i, Adr *a, int64_t off)
{
	Fn *fn = l->fn;
	Ref r, t;
	int64_t k, v;
	int j, pass;
	Ins ld;

	r = R;
	k = wadd(a->k, off);
	/* the pointer, the term taken once, goes first */
	for (pass=0; pass<2; pass++)
		for (j=0; j<=a->n; j++) {
			int64_t c = j < a->n ? a->t[j].c : a->iv ? a->c : 0;

			if (!c || (c == 1) != (pass == 0))
				continue;
			t = j < a->n ? a->t[j].r : a->iv->arg[!latcharg(a->iv, l->b)];
			if (isconbits(fn, t, &v)) {
				k = wadd(k, wmul(c, v));
				continue;
			}
			if (c != 1)
				t = c > 0 && !(c & (c-1))
					? emitpre(l, Oshl, Kl, t, getcon(__builtin_ctzll(c), fn))
					: emitpre(l, Omul, Kl, t, getcon(c, fn));
			r = req(r, R) ? t : emitpre(l, Oadd, Kl, r, t);
		}
	if (req(r, R))
		r = getcon(k, fn);
	else if (k)
		r = emitpre(l, Oadd, Kl, r, getcon(k, fn));
	ld = *i;
	ld.to = newtmp("lfv", i->cls, fn);
	ld.arg[0] = r;
	addins(&l->pre->ins, &l->pre->nins, &ld);
	return ld.to;
}

static int
fits(Fn *fn, Ins *s, Ins *l)
{
	int k;

	if (l->op != Oload)
		return 0;
	k = s->op == Ostorew ? Kw : s->op == Ostorel ? Kl
		: s->op == Ostores ? Ks : s->op == Ostored ? Kd : -1;
	if (k != l->cls)
		return 0;
	/* a constant, or a value of the very class the load gives */
	if (rtype(s->arg[0]) == RCon)
		return 1;
	return rtype(s->arg[0]) == RTmp && s->arg[0].val >= Tmp0
		&& fn->tmp[s->arg[0].val].cls == k;
}

static Phi *
newphi(Lp *l, int cls, Ref init, Ref next)
{
	Phi *p;

	p = alloc(sizeof *p);
	memset(p, 0, sizeof *p);
	p->to = newtmp("lfp", cls, l->fn);
	p->cls = cls;
	p->narg = 2;
	p->arg = vnew(2, sizeof p->arg[0], PFn);
	p->blk = vnew(2, sizeof p->blk[0], PFn);
	p->arg[0] = init;
	p->blk[0] = l->pre;
	p->arg[1] = next;
	p->blk[1] = l->b;
	p->visit = -7;  /* isfwd */
	p->link = l->b->phi;
	l->b->phi = p;
	return p;
}

/* the loop's loads that a store of an earlier iteration feeds */
static int
fwdloop(Lp *l)
{
	Fn *fn = l->fn;
	Mac m[NAcc];
	Ins *i;
	Phi *p;
	Ref v, init[NDist];
	int64_t step, adv;
	int n, nst, nphi, j, x, d, e, y;

	n = nst = 0;
	for (i=l->b->ins; i<&l->b->ins[l->b->nins]; i++) {
		if (isload(i->op) || isstore(i->op)) {
			if (n == NAcc)
				return 0;
			m[n].i = i;
			m[n].st = isstore(i->op) != 0;
			m[n].sz = m[n].st ? storesz(i) : loadsz(i);
			nst += m[n].st;
			n++;
		} else if (pinned(i) && i->op != Onop && i->op != Odbgloc)
			return 0;
	}
	if (!nst || nst == n)
		return 0;
	for (j=0; j<n; j++)
		address(l, &m[j].a, m[j].i->arg[m[j].st]);
	nphi = 0;
	for (j=0; j<n; j++) {
		if (m[j].st || !m[j].a.ok)
			continue;
		adv = 0;
		if (m[j].a.iv) {
			if (!ivstep(l, m[j].a.iv, &step))
				continue;
			adv = wmul(step, m[j].a.c);
		}
		for (d=1; d<=NDist; d++) {
			if (nphi + d > NPhi || (d > 1 && !adv))
				break;
			/* the last one is the value that stays */
			for (x=n-1; x>=0; x--)
				if (m[x].st && sameadr(&m[x].a, &m[j].a)
				&& m[x].a.k == wadd(m[j].a.k, wmul(d, adv))
				&& fits(fn, m[x].i, m[j].i)
				&& clear(fn, m, n, x, j, d, adv))
					break;
			if (x < 0)
				continue;
			/* iteration one reads the d - 1 addresses after its own */
			for (e=1; e<d; e++) {
				for (y=0; y<n; y++)
					if (!m[y].st && sameadr(&m[y].a, &m[j].a)
					&& m[y].sz >= m[j].sz
					&& m[y].a.k == wadd(m[j].a.k, wmul(e, adv)))
						break;
				if (y == n)
					break;
			}
			if (e < d)
				continue;
			for (e=0; e<d; e++)
				init[e] = before(l, m[j].i, &m[j].a, wmul(e, adv));
			v = m[x].i->arg[0];
			for (e=d-1; e>=0; e--) {
				p = newphi(l, m[j].i->cls, init[e], v);
				v = p->to;
				nphi++;
			}
			/* the access stays listed (a load's address is all the
			 * checks read of it), the instruction is a copy */
			*m[j].i = (Ins){.op = Ocopy, .cls = m[j].i->cls,
				.to = m[j].i->to, .arg = {v, R}};
			break;
		}
	}
	return nphi;
}

/* is r one of the phis this pass put at the head of lb? */
static int
isfwd(Blk *lb, Ref r)
{
	Phi *p;

	for (p=lb->phi; p && p->visit == -7; p=p->link)
		if (req(p->to, r))
			return 1;
	return 0;
}

/* every use of a load that became a copy of its phi reads the phi: left in,
 * the copy is a move in the very chain the loop waits for */
static void
usephi(Fn *fn, Blk *lb)
{
	Blk *b;
	Phi *p;
	Ins *i, *c;
	uint n;
	int k;

#define THRU(r) \
	while (rtype(r) == RTmp && (r).val >= Tmp0 \
	&& (c = fn->tmp[(r).val].def) && fn->tmp[(r).val].bid == lb->id \
	&& c >= lb->ins && c < &lb->ins[lb->nins] && c->op == Ocopy \
	&& req(c->to, r) && isfwd(lb, c->arg[0])) \
		(r) = c->arg[0]
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				THRU(p->arg[n]);
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				if (b != lb || i->op != Ocopy || !isfwd(lb, i->arg[0]))
					THRU(i->arg[k]);
		THRU(b->jmp.arg);
	}
#undef THRU
}

int
loopfwd(Fn *fn)
{
	Lp l;
	Blk *b;
	Phi *p;
	uint n, nb;
	int k, any, ready;

	any = ready = 0;
	nb = fn->nblk;
	for (n=0; n<nb; n++) {
		b = fn->rpo[n];
		if (b->npred != 2 || b->nsw || (b->s1 != b && b->s2 != b)
		|| !b->phi || b->pred[0] == b->pred[1])
			continue;
		k = b->pred[0] == b;
		if (b->pred[!k] != b)
			continue;
		l = (Lp){fn, b, b->pred[k]};
		if (l.pre->jmp.type != Jjmp || l.pre->s1 != b)
			continue;
		if (!ready) {
			filluse(fn);
			fillalias(fn);
			ready = 1;
		}
		if (fwdloop(&l)) {
			any = 1;
			usephi(fn, b);
			for (p=b->phi; p; p=p->link)
				p->visit = 0;
			filluse(fn);
			fillalias(fn);
		}
	}
	return any;
}
