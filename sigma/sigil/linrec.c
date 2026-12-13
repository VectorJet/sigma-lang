#include "all.h"
#include "sigil.h"

/* Linear-recurrence unrolling (-O2).
 *
 * A counted loop whose only carried values are a counter k and an
 * accumulator c with
 *
 *     c' = (c * A + inv + beta * k) [& (2^w - 1)]        k' = k + s
 *
 * (inv: loop-invariant terms) has a serial dependence through c of one
 * multiply and an add per iteration.  N steps compose into one affine map
 *
 *     c_N = c * A^N + (inv + beta*k) * P + beta * s * Q
 *       P = sum_{m<N} A^(N-1-m),   Q = sum_{m<N} m * A^(N-1-m)
 *
 * (all modulo 2^64; a 2^w-1 mask commutes with + and *), so the loop is
 * entered through a fast loop that performs N iterations per trip and
 * falls into the original loop for whatever remains.  The checks the
 * source language puts in such loops are removed first by ranges(), so the
 * body being matched is the plain arithmetic.
 *
 * Matched shape (after simplcfg/gcm):
 *     P:  jmp H
 *     H:  k = phi P:k0 L:kn ; c = phi P:c0 L:cn ; t = cslt/cult k, B ; jnz t, L, X
 *     L:  the expression for cn, kn = add k, s ; jmp H
 * with k0, B constants, s > 0.
 *
 * requires rpo pred use dom ssa; returns whether the CFG changed
 */

enum { MaxLeaf = 16 };

typedef struct {
	Fn *fn;
	Blk *h, *l;
	Ref kphi, cphi;
	uint64_t a, konst, beta;
	int aset;
	Ref inv[MaxLeaf];
	int ninv;
	Ins *used[MaxLeaf * 2 + 4];
	int nused;
	int bad;
} Pat;

static int
isconv(Fn *fn, Ref r, int64_t *v)
{
	return isconbits(fn, r, v);
}

static void
leaf(Pat *p, Ref e)
{
	Fn *fn = p->fn;
	Tmp *t;
	Ins *d;
	int64_t v;
	Ref x, y;

	if (p->bad)
		return;
	if (isconv(fn, e, &v)) {
		p->konst += (uint64_t)v;
		return;
	}
	if (rtype(e) != RTmp) {
		p->bad = 1;
		return;
	}
	if (req(e, p->kphi)) {
		p->beta++;
		return;
	}
	if (req(e, p->cphi)) {
		if (p->aset)
			p->bad = 1;
		p->aset = 1;
		p->a = 1;
		return;
	}
	t = &fn->tmp[e.val];
	if (t->bid != p->h->id && t->bid != p->l->id) {
		if (p->ninv == MaxLeaf)
			p->bad = 1;
		else
			p->inv[p->ninv++] = e;
		return;
	}
	d = t->def;
	if (!d || t->bid != p->l->id || t->nuse != 1 || p->nused >= (int)(sizeof p->used / sizeof p->used[0])) {
		p->bad = 1;
		return;
	}
	p->used[p->nused++] = d;
	if (d->op == Oadd && d->cls == Kl) {
		leaf(p, d->arg[0]);
		leaf(p, d->arg[1]);
		return;
	}
	if (d->op == Omul && d->cls == Kl) {
		x = d->arg[0];
		y = d->arg[1];
		if (isconv(fn, x, &v)) {
			x = d->arg[1];
			y = d->arg[0];
		}
		if (!isconv(fn, y, &v) || !req(x, p->cphi) || p->aset) {
			p->bad = 1;
			return;
		}
		p->aset = 1;
		p->a = (uint64_t)v;
		return;
	}
	p->bad = 1;
}

static uint64_t
mul64(uint64_t a, uint64_t b)
{
	return a * b;
}

static Ref
addi(Blk *b, Fn *fn, int op, int cls, Ref x, Ref y)
{
	Ref t;
	Ins i;

	t = newtmp("lr", cls, fn);
	i = (Ins){.op = op, .cls = cls, .to = t, .arg = {x, y}};
	addins(&b->ins, &b->nins, &i);
	return t;
}

/* a 32-bit constant as the Kw operand sigil expects */
static Ref
con32(Fn *fn, uint64_t v)
{
	return getcon((int64_t)(int32_t)(uint32_t)v, fn);
}

static Phi *
newphi(Fn *fn, Ref to, int cls, Blk *b0, Ref a0, Blk *b1)
{
	Phi *p;

	(void)fn;
	p = alloc(sizeof *p);
	p->to = to;
	p->cls = cls;
	p->arg = vnew(0, sizeof p->arg[0], PFn);
	p->blk = vnew(0, sizeof p->blk[0], PFn);
	vgrow(&p->arg, 2);
	vgrow(&p->blk, 2);
	p->narg = 2;
	p->blk[0] = b0;
	p->arg[0] = a0;
	p->blk[1] = b1;
	return p;
}

static int
one(Fn *fn, Blk *h)
{
	Blk *l, *pb, *x;
	Phi *ph, *kp, *cp;
	Ins *i, *cmp, *kn_def, *used_k;
	Pat pat;
	Ref cn, kn, e, c0, k0r, bound;
	int64_t k0, s, bnd, v;
	uint64_t M, trip, ap, P, Q, AN, Hconst, lim, m;
	int N, d, masked, nph, kidx, cidx, pidx;
	Blk *fb, *eb;
	Ref kf, cf, knew, cnew, invsum, cond;
	Ins ni;
	int ci, ki;
	int cmpop;

	if (h->npred != 2 || h->jmp.type != Jjnz || !h->phi)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	l = h->s1;
	x = h->s2;
	if (!l || !x || l == h || x == h || l->npred != 1 || l->pred[0] != h)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	if (l->jmp.type != Jjmp || l->s1 != h)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	pb = h->pred[0] == l ? h->pred[1] : h->pred[0];
	if (pb == l || pb->jmp.type != Jjmp || pb->s1 != h)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	/* h: only the compare */
	cmp = 0;
	for (i=h->ins; i<&h->ins[h->nins]; i++) {
		if (i->op == Onop)
			continue;
		if (cmp)
			{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
		cmp = i;
	}
	if (!cmp || !req(cmp->to, h->jmp.arg))
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	if (cmp->op != Ocsltl && cmp->op != Ocultl)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	cmpop = cmp->op;
	if (!isconbits(fn, cmp->arg[1], &bnd) || bnd < 0)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	bound = cmp->arg[1];
	(void)bound;
	/* two phis */
	nph = 0;
	kp = cp = 0;
	for (ph=h->phi; ph; ph=ph->link) {
		if (sigil_type_is_address(ph->sigil_ty))
			return 0;
		nph++;
		if (ph->cls != Kl || ph->narg != 2)
			{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
		if (req(ph->to, cmp->arg[0]))
			kp = ph;
		else
			cp = ph;
	}
	if (nph != 2 || !kp || !cp)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	ki = kp->blk[0] == l ? 1 : 0; /* index of the P-side arg */
	k0r = kp->arg[ki];
	kn = kp->arg[!ki];
	ci = cp->blk[0] == l ? 1 : 0;
	c0 = cp->arg[ci];
	cn = cp->arg[!ci];
	if (kp->blk[ki] != pb || cp->blk[ci] != pb)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	if (!isconbits(fn, k0r, &k0) || k0 < 0 || bnd <= k0)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	/* kn = add k, s */
	if (rtype(kn) != RTmp)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	kn_def = fn->tmp[kn.val].def;
	if (!kn_def || fn->tmp[kn.val].bid != l->id || kn_def->op != Oadd)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	if (req(kn_def->arg[0], kp->to) && isconbits(fn, kn_def->arg[1], &s))
		;
	else if (req(kn_def->arg[1], kp->to) && isconbits(fn, kn_def->arg[0], &s))
		;
	else
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	if (s <= 0)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	/* cn = [and] expr */
	memset(&pat, 0, sizeof pat);
	pat.fn = fn;
	pat.h = h;
	pat.l = l;
	pat.kphi = kp->to;
	pat.cphi = cp->to;
	M = ~0ull;
	masked = 0;
	if (rtype(cn) != RTmp || fn->tmp[cn.val].bid != l->id || !fn->tmp[cn.val].def)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	i = fn->tmp[cn.val].def;
	if (i->op == Oand && i->cls == Kl && isconbits(fn, i->arg[1], &v)
	&& v > 0 && (((uint64_t)v + 1) & (uint64_t)v) == 0
	&& rtype(i->arg[0]) == RTmp) {
		M = (uint64_t)v;
		masked = 1;
		pat.used[pat.nused++] = i;
		e = i->arg[0];
	} else
		e = cn;
	if (!masked) {
		/* the expression root itself */
		i = fn->tmp[e.val].def;
	}
	/* a root add/mul counts as the first node; parse via leaf() but the
	 * root temp is the cn value used by the phi, so allow its use */
	{
		Tmp *rt = &fn->tmp[e.val];

		if (rt->bid != l->id || !rt->def)
			{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
		/* the phi use is accounted for in nuse of cn when unmasked */
		if (masked ? rt->nuse != 1 : rt->nuse != 1)
			{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	}
	leaf(&pat, e);
	if (pat.bad || !pat.aset)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	/* every live instruction of l must be part of the match */
	for (i=l->ins; i<&l->ins[l->nins]; i++) {
		int ok;

		if (i->op == Onop)
			continue;
		ok = i == kn_def;
		for (d=0; d<pat.nused; d++)
			if (pat.used[d] == i)
				ok = 1;
		if (!ok)
			{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	}
	/* k's step must not feed anything else and the tmps must not escape */
	if (fn->tmp[kn.val].nuse != 1)
		{ if (debug['L']) fprintf(stderr, "linrec: reject line %d\n", __LINE__); return 0; }
	/* unroll factor from the trip count.  The composition is exact for any
	 * N, so a modest constant trip count is composed whole and the fast
	 * loop runs once (the loop is a closed form); longer ones are cut
	 * into trips of the best divisor, with the original loop finishing. */
	trip = (uint64_t)(bnd - k0 + s - 1) / (uint64_t)s;
	if (trip < 8)
		{ if (debug['L']) fprintf(stderr, "linrec: short trip\n"); return 0; }
	if (trip <= 65536)
		N = (int)trip;
	else {
		N = 0;
		for (d=64; d>=8; d--)
			if (trip % d == 0) {
				N = d;
				break;
			}
		if (!N)
			N = 16;
	}
	/* composition constants: P = sum A^e, R = sum e*A^e (e < N),
	 * Q = (N-1)*P - R, AN = A^N, all modulo 2^64 */
	AN = 1;
	P = 0;
	Q = 0;
	for (m=0; m<(uint64_t)N; m++) {
		P += AN;
		Q += m * AN;
		AN = mul64(AN, pat.a);
	}
	Q = (uint64_t)(N - 1) * P - Q;
	ap = pat.beta;
	lim = (uint64_t)bnd - (uint64_t)(N - 1) * (uint64_t)s;
	Hconst = pat.konst * P + ap * (uint64_t)s * Q;

	/* ---- surgery ----
	 * The fast loop carries k, the accumulator and hk = (inv + beta*k)*P +
	 * beta*s*Q as an induction value (one add per trip).  A 2^32-1 mask
	 * makes everything 32-bit arithmetic, so it runs in Kw with no mask. */
	{
		int cc = masked && M == 0xffffffffull ? Kw : Kl;
		uint64_t hk0c = Hconst + (uint64_t)k0 * ap * P;
		uint64_t stepc = (uint64_t)N * (uint64_t)s * ap * P;
		Ref stp, kst, hk0, c0v, anr, hkf, hkn, x1, cnl, h0, one_;
		Phi *fh, *fc2, *fk2;

		(void)one_;
		/* preheader: hk0, the entry accumulator, hoisted constants */
		if (pat.ninv > 0) {
			invsum = pat.inv[0];
			for (d=1; d<pat.ninv; d++)
				invsum = addi(pb, fn, Oadd, Kl, invsum, pat.inv[d]);
			h0 = addi(pb, fn, Omul, Kl, invsum, getcon((int64_t)P, fn));
			h0 = addi(pb, fn, Oadd, Kl, h0, getcon((int64_t)hk0c, fn));
			hk0 = h0;
			if (cc == Kw)
				hk0 = addi(pb, fn, Ocopy, Kw, h0, R);
		} else
			hk0 = cc == Kw ? con32(fn, hk0c) : getcon((int64_t)hk0c, fn);
		if (cc == Kw) {
			if (isconbits(fn, c0, &v))
				c0v = con32(fn, (uint64_t)v);
			else
				c0v = addi(pb, fn, Ocopy, Kw, c0, R);
			anr = addi(pb, fn, Ocopy, Kw, con32(fn, AN), R);
		} else {
			c0v = c0;
			anr = addi(pb, fn, Ocopy, Kl, getcon((int64_t)AN, fn), R);
		}

		stp = addi(pb, fn, Ocopy, cc,
			cc == Kw ? con32(fn, stepc) : getcon((int64_t)stepc, fn), R);
		kst = addi(pb, fn, Ocopy, Kl,
			getcon((int64_t)((uint64_t)N * (uint64_t)s), fn), R);
		fb = newblk();
		fb->name = strf(PFn, "%s.lr", h->name ? h->name : "loop");
		fb->link = pb->link;
		pb->link = fb;
		fb->jmp.type = Jjnz;
		fb->s1 = fb;
		kf = newtmp("lrk", Kl, fn);
		cf = newtmp("lrc", cc, fn);
		hkf = newtmp("lrh", cc, fn);
		fk2 = newphi(fn, kf, Kl, pb, k0r, fb);
		fc2 = newphi(fn, cf, cc, pb, c0v, fb);
		fh = newphi(fn, hkf, cc, pb, hk0, fb);
		fk2->link = fc2;
		fc2->link = fh;
		fh->link = 0;
		fb->phi = fk2;

		x1 = addi(fb, fn, Omul, cc, cf, anr);
		cnew = addi(fb, fn, Oadd, cc, x1, hkf);
		if (cc == Kl && masked)
			cnew = addi(fb, fn, Oand, Kl, cnew, getcon((int64_t)M, fn));
		hkn = addi(fb, fn, Oadd, cc, hkf, stp);
		knew = addi(fb, fn, Oadd, Kl, kf, kst);
		cond = newtmp("lrt", Kw, fn);
		ni = (Ins){.op = cmpop, .cls = Kw, .to = cond,
			.arg = {knew, getcon((int64_t)lim, fn)}};
		addins(&fb->ins, &fb->nins, &ni);
		fb->jmp.arg = cond;
		fk2->arg[1] = knew;
		fc2->arg[1] = cnew;
		fh->arg[1] = hkn;
		/* the fast loop leaves through its own block, where the 32-bit
		 * accumulator is widened once */
		eb = newblk();
		eb->name = strf(PFn, "%s.lx", h->name ? h->name : "loop");
		eb->link = fb->link;
		fb->link = eb;
		eb->jmp.type = Jjmp;
		eb->s1 = h;
		fb->s2 = eb;
		cnl = cnew;
		if (cc == Kw)
			cnl = addi(eb, fn, Oextuw, Kl, cnew, R);

		/* pb enters the fast loop; h now comes from the exit block */
		pb->s1 = fb;
		kp->blk[ki] = eb;
		kp->arg[ki] = knew;
		cp->blk[ci] = eb;
		cp->arg[ci] = cnl;
	}
	(void)kidx;
	(void)cidx;
	(void)pidx;
	(void)used_k;
	return 1;
}

int
linrec(Fn *fn)
{
	Blk *h;
	int ch;

	ch = 0;
	for (h=fn->start; h; h=h->link)
		if (one(fn, h))
			ch = 1;
	if (ch) {
		fillcfg(fn);
		filluse(fn);
		filldom(fn);
	}
	return ch;
}
