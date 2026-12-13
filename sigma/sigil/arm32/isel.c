#include "all.h"

/* A data-processing immediate is an 8-bit value rotated right by an even
 * amount. */
int
arm32_encimm(uint32_t v)
{
	int r;

	for (r=0; r<32; r+=2)
		if ((r ? (v << r | v >> (32-r)) : v) <= 0xff)
			return 1;
	return 0;
}

enum Imm {
	Iother,
	Iplo, /* encodable as it is */
	Ineg, /* its negation is */
};

static enum Imm
imm(Con *c, int64_t *pn)
{
	int64_t n;

	if (c->type != CBits)
		return Iother;
	n = (int32_t)c->bits.i;
	if (arm32_encimm((uint32_t)n)) {
		*pn = n;
		return Iplo;
	}
	if (arm32_encimm((uint32_t)-n)) {
		*pn = -n;
		return Ineg;
	}
	return Iother;
}

static void
fixarg(Ref *pr, int k, int phi, Fn *fn)
{
	Con *c;
	Ref r0, r1;
	int s;

	r0 = *pr;
	switch (rtype(r0)) {
	case RCon:
		c = &fn->con[r0.val];
		if (c->type == CAddr && (c->sym.type & (SExt | SThr)))
			die("arm32: external and thread-local symbols are not supported");
		if (KBASE(k) != 0)
			die("arm32: floating point is not supported yet");
		if (phi && c->type != CAddr)
			return;
		r1 = newtmp("isel", k, fn);
		emit(Ocopy, k, r1, r0, R);
		*pr = r1;
		break;
	case RTmp:
		s = fn->tmp[r0.val].slot;
		if (s == -1)
			break;
		r1 = newtmp("isel", Kw, fn);
		emit(Oaddr, Kw, r1, SLOT(s), R);
		*pr = r1;
		break;
	}
}

static int
selcmp(Ref arg[2], int k, Fn *fn)
{
	Ref r, *iarg;
	Con *c;
	int swap, cmp, fix;
	int64_t n;

	if (KBASE(k) == 1)
		die("arm32: floating point is not supported yet");
	swap = rtype(arg[0]) == RCon;
	if (swap) {
		r = arg[1];
		arg[1] = arg[0];
		arg[0] = r;
	}
	fix = 1;
	cmp = Oacmp;
	r = arg[1];
	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		switch (imm(c, &n)) {
		default:
			break;
		case Iplo:
			fix = 0;
			break;
		case Ineg:
			cmp = Oacmn;
			r = getcon(n, fn);
			fix = 0;
			break;
		}
	}
	emit(cmp, k, R, arg[0], r);
	iarg = curi->arg;
	fixarg(&iarg[0], k, 0, fn);
	if (fix)
		fixarg(&iarg[1], k, 0, fn);
	return swap;
}

static int
callable(Ref r, Fn *fn)
{
	Con *c;

	if (rtype(r) == RTmp)
		return 1;
	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		if (c->type == CAddr)
		if (c->bits.i == 0)
			return 1;
	}
	return 0;
}

static Blk *curblk;

/* the instruction of block b defining temp r, if any */
static Ins *
bdef(Blk *b, Ref r)
{
	Ins *i;

	if (rtype(r) != RTmp)
		return 0;
	for (i=&b->ins[b->nins]; i>b->ins;)
		if (req((--i)->to, r))
			return i;
	return 0;
}

static int
single(Fn *fn, Ref r)
{
	return rtype(r) == RTmp && fn->tmp[r.val].nuse == 1;
}

static int
commutes(int op)
{
	return op == Oadd || op == Oand || op == Oor || op == Oxor
		|| op == Omul;
}

static void
sel(Ins i, Fn *fn)
{
	Ref *iarg;
	Ins *i0;
	int ck, cc, n;

	if (INRANGE(i.op, Oalloc, Oalloc1)) {
		i0 = curi - 1;
		salloc(i.to, i.arg[0], fn);
		fixarg(&i0->arg[0], Kw, 0, fn);
		return;
	}
	if (iscmp(i.op, &ck, &cc)) {
		emit(Oflag, i.cls, i.to, R, R);
		i0 = curi;
		if (selcmp(i.arg, ck, fn))
			i0->op += cmpop(cc);
		else
			i0->op += cc;
		return;
	}
	if (i.op == Ocall)
	if (callable(i.arg[0], fn)) {
		emiti(i);
		return;
	}
	if (KBASE(i.cls) == 0 && commutes(i.op)
	&& rtype(i.arg[0]) == RCon && rtype(i.arg[1]) != RCon) {
		Ref t = i.arg[0];
		i.arg[0] = i.arg[1];
		i.arg[1] = t;
	}
	/* multiplication by 2^k is a shift */
	if (i.op == Omul && KBASE(i.cls) == 0 && optlevel >= 1)
	for (n=0; n<2; n++) {
		Ref cr = i.arg[n];
		int64_t v;

		if (rtype(cr) != RCon || fn->con[cr.val].type != CBits)
			continue;
		v = (uint32_t)fn->con[cr.val].bits.i;
		if (v > 0 && (v & (v-1)) == 0) {
			int sh = 0;

			while ((1LL<<sh) < v)
				sh++;
			if (sh < 32) {
				i.op = Oshl;
				i.arg[0] = i.arg[n^1];
				i.arg[1] = getcon(sh, fn);
				break;
			}
		}
	}
	/* constant right operands that fit the instruction's immediate form */
	if (KBASE(i.cls) == 0 && rtype(i.arg[1]) == RCon
	&& fn->con[i.arg[1].val].type == CBits) {
		int64_t n, v = (int32_t)fn->con[i.arg[1].val].bits.i;
		int ok = 0;

		switch (i.op) {
		case Oadd:
		case Osub:
			switch (imm(&fn->con[i.arg[1].val], &n)) {
			case Iplo:
				ok = 1;
				break;
			case Ineg:
				i.op = i.op == Oadd ? Osub : Oadd;
				i.arg[1] = getcon(n, fn);
				ok = 1;
				break;
			default:
				break;
			}
			break;
		case Osar:
		case Oshr:
		case Oshl:
			/* shift counts are taken modulo 32 */
			i.arg[1] = getcon(v & 31, fn);
			ok = 1;
			break;
		case Oand:
			/* and with an encodable complement is a bic */
			if (arm32_encimm((uint32_t)v) || arm32_encimm(~(uint32_t)v))
				ok = 1;
			break;
		case Oor:
			if (arm32_encimm((uint32_t)v))
				ok = 1;
			break;
		case Oxor:
			/* an xor with all ones is an mvn */
			if (arm32_encimm((uint32_t)v) || (uint32_t)v == 0xffffffffu)
				ok = 1;
			break;
		}
		if (ok) {
			emiti(i);
			iarg = curi->arg;
			fixarg(&iarg[0], argcls(&i, 0), 0, fn);
			return;
		}
	}
	if (i.op != Onop) {
		emiti(i);
		iarg = curi->arg; /* fixarg() can change curi */
		fixarg(&iarg[0], argcls(&i, 0), 0, fn);
		fixarg(&iarg[1], argcls(&i, 1), 0, fn);
	}
}

/* cmn/cmp a, b for the overflow tests; small constants stay immediates.
 * signedonly: a+(-n) and a-n agree on V (not on C), so a negative
 * constant may become a cmp */
static void
ovfcmp(int k, Ref a, Ref b, int signedonly, Fn *fn)
{
	Ref *ia;
	int64_t n;

	if (rtype(b) == RCon) {
		switch (imm(&fn->con[b.val], &n)) {
		case Iplo:
			emit(Oacmn, k, R, a, b);
			fixarg(&curi->arg[0], k, 0, fn);
			return;
		case Ineg:
			if (signedonly) {
				emit(Oacmp, k, R, a, getcon(n, fn));
				fixarg(&curi->arg[0], k, 0, fn);
				return;
			}
			break;
		default:
			break;
		}
	}
	emit(Oacmn, k, R, a, b);
	ia = curi->arg;
	fixarg(&ia[0], k, 0, fn);
	fixarg(&ia[1], k, 0, fn);
}

/* checked add/sub overflow tests become flags: the sigma front end spells
 * signed add overflow as ((a^r) & (b^r)) < 0 with r = a+b, signed sub as
 * ((a^b) & (a^r)) < 0 with r = a-b, and unsigned add as r < a.  cmn/cmp
 * set V and C for exactly those conditions, so test them directly.
 * returns the jump condition (a flag-based Jjf type) or 0 */
static int
ovfjmp(Blk *b, Ref f, Fn *fn)
{
	Ins *c, *x, *t1, *t2, *r;
	Ref a, ra, rb;
	int k, issub;

	c = bdef(b, f);
	if (!c || !single(fn, f) || (c->cls != Kw))
		return 0;
	if (c->op == Ocultw) {
		/* r < a for r = add a, bb */
		k = Kw;
		r = bdef(b, c->arg[0]);
		if (!r || r->op != Oadd || r->cls != k)
			return 0;
		if (!req(c->arg[1], r->arg[0]) && !req(c->arg[1], r->arg[1])) {
			/* r = x+C, a = x+c1 (ovflin.c): the test is a + (C-c1) */
			int64_t q;

			if (!ovflin_diff(c->arg[0], c->arg[1], k, &q))
				return 0;
			ra = c->arg[1];
			*c = (Ins){.op = Onop};
			ovfcmp(k, ra, getcon(q, fn), 0, fn);
			return Jjfiuge;
		}
		ra = r->arg[0];
		rb = r->arg[1];
		if (rtype(ra) == RCon) {
			a = ra;
			ra = rb;
			rb = a;
		}
		if (rtype(ra) == RCon)
			return 0;
		*c = (Ins){.op = Onop};
		ovfcmp(k, ra, rb, 0, fn);
		return Jjfiuge;
	}
	if (c->op != Ocsltw)
		return 0;
	k = Kw;
	if (!req(c->arg[1], CON_Z) || !single(fn, c->arg[0]))
		return 0;
	x = bdef(b, c->arg[0]);
	if (!x || x->op != Oand || x->cls != k)
		return 0;
	if (!single(fn, x->arg[0]) || !single(fn, x->arg[1]))
		return 0;
	t1 = bdef(b, x->arg[0]);
	t2 = bdef(b, x->arg[1]);
	if (!t1 || !t2 || t1->op != Oxor || t2->op != Oxor || t1->cls != k || t2->cls != k)
		return 0;
	/* t1 = xor, t2 = xor share one operand c; o1, o2 are the others.
	 * add: x = (p^res) & (q^res), res = p+q      -> c == res
	 * sub: x = (a^b) & (a^res),   res = a-b      -> c == a */
	{
		Ref c0 = R, o1 = R, o2 = R;
		int found = 0, u, v;

		for (u=0; u<2 && !found; u++)
		for (v=0; v<2 && !found; v++)
			if (req(t1->arg[u], t2->arg[v])) {
				c0 = t1->arg[u];
				o1 = t1->arg[!u];
				o2 = t2->arg[!v];
				found = 1;
			}
		if (!found)
			return 0;
		issub = -1;
		r = bdef(b, c0);
		if (r && r->cls == k && r->op == Oadd
		&& ((req(o1, r->arg[0]) && req(o2, r->arg[1]))
		 || (req(o1, r->arg[1]) && req(o2, r->arg[0]))))
			issub = 0;
		if (issub < 0) {
			/* sub: res is o1 or o2, the other is b, and c is a */
			r = bdef(b, o2);
			if (r && r->cls == k && r->op == Osub
			&& req(r->arg[0], c0) && req(r->arg[1], o1))
				issub = 1;
			else {
				r = bdef(b, o1);
				if (r && r->cls == k && r->op == Osub
				&& req(r->arg[0], c0) && req(r->arg[1], o2))
					issub = 1;
			}
		}
		if (issub < 0) {
			/* reassociated (ovflin.c): res = p+q (add, c0 = res)
			 * or res = a-q (sub, c0 = a) */
			if (ovflin_sum(fn, c0, o1, o2, 0, k)) {
				ra = o1; rb = o2; issub = 0;
			} else if (ovflin_sum(fn, c0, o2, o1, 0, k)) {
				ra = o2; rb = o1; issub = 0;
			} else if (ovflin_sum(fn, o2, c0, o1, 1, k)) {
				ra = c0; rb = o1; issub = 1;
			} else if (ovflin_sum(fn, o1, c0, o2, 1, k)) {
				ra = c0; rb = o2; issub = 1;
			} else
				return 0;
			goto fused;
		}
	}
	ra = r->arg[0];
	rb = r->arg[1];
	if (rtype(ra) == RCon) {
		if (issub)
			return 0;
		a = ra;
		ra = rb;
		rb = a;
	}
	if (rtype(ra) == RCon)
		return 0;
fused:
	*c = (Ins){.op = Onop};
	*x = (Ins){.op = Onop};
	*t1 = (Ins){.op = Onop};
	*t2 = (Ins){.op = Onop};
	if (issub) {
		selcmp((Ref[]){ra, rb}, k, fn);
	} else {
		ovfcmp(k, ra, rb, 1, fn);
	}
	return Jjffuo;
}

static void
seljmp(Blk *b, Fn *fn)
{
	Ref r;
	Ins *i, *ir;
	int ck, cc, use;

	if (b->jmp.type == Jswitch) {
		selswitch(b, fn);
		return;
	}
	if (b->jmp.type == Jret0
	|| b->jmp.type == Jjmp
	|| b->jmp.type == Jhlt)
		return;
	assert(b->jmp.type == Jjnz);
	r = b->jmp.arg;
	if (optlevel >= 2) {
		cc = ovfjmp(b, r, fn);
		if (cc) {
			b->jmp.arg = R;
			b->jmp.type = cc;
			return;
		}
	}
	use = -1;
	b->jmp.arg = R;
	ir = 0;
	i = &b->ins[b->nins];
	while (i > b->ins)
		if (req((--i)->to, r)) {
			use = fn->tmp[r.val].nuse;
			ir = i;
			break;
		}
	if (ir && use == 1
	&& iscmp(ir->op, &ck, &cc)) {
		if (selcmp(ir->arg, ck, fn))
			cc = cmpop(cc);
		b->jmp.type = Jjf + cc;
		*ir = (Ins){.op = Onop};
	}
	else {
		selcmp((Ref[]){r, CON_Z}, Kw, fn);
		b->jmp.type = Jjfine;
	}
}

void
arm32_isel(Fn *fn)
{
	Blk *b, **sb;
	Ins *i;
	Phi *p;
	uint n;

	fastalloc_slots(fn, 0);
	if (optlevel >= 2 && !skip("ovflin"))
		ovflin_fill(fn);

	for (b=fn->start; b; b=b->link) {
		curi = &insb[NIns];
		for (sb=(Blk*[3]){b->s1, b->s2, 0}; *sb; sb++)
			for (p=(*sb)->phi; p; p=p->link) {
				for (n=0; p->blk[n] != b; n++)
					assert(n+1 < p->narg);
				fixarg(&p->arg[n], p->cls, 1, fn);
			}
		seljmp(b, fn);
		curblk = b;
		for (i=&b->ins[b->nins]; i!=b->ins;)
			sel(*--i, fn);
		idup(b, curi, &insb[NIns]-curi);
	}
	ovflin_free();

	if (debug['I']) {
		fprintf(stderr, "\n> After instruction selection:\n");
		printfn(fn, stderr);
	}
}
