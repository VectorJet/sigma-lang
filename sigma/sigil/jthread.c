/*
 * jthread.c — a branch on a constant phi goes straight to its target.
 *
 * A helper that returns a T!E, once inlined and its result slot promoted
 * (main.c, splitagain), leaves the tag as a phi of the constants its rets
 * stored, and the caller's match or `?` tests it at once:
 *
 *     B:  tag = phi P1:0, P2:1 ;  c = ceq tag, 0 ;  jnz c, Ok, Err
 *
 * The predecessor decides the branch, so P1 gets a copy of B that ends in
 * `jmp Ok` (LLVM's jump threading, one block deep). What B defines then has
 * two definitions, and ssa() joins them: B's phis become copies in its
 * predecessors first, so every definition is an instruction.
 *
 * Around it, what makes the test visible and the result small enough to be
 * inlined in turn: copies and constants propagated, constant branches taken,
 * dead instructions dropped, a block merged into its only predecessor.
 */
#include "all.h"
#include "sigil.h"

enum {
	MaxClone = 10, /* instructions of a block copied for one predecessor */
	MaxRound = 6,
};

static int
bitcon(Fn *fn, Ref r)
{
	return rtype(r) == RCon && fn->con[r.val].type == CBits;
}

/* fold i if its arguments, replaced by val[], are constants; 1 and *pr */
static int
foldins(Fn *fn, Ins *i, Ref a0, Ref a1, Ref *pr)
{
	Con c, z, *l, *r;

	if (KBASE(i->cls) != 0 || !optab[i->op].canfold || !bitcon(fn, a0)
	|| (!req(a1, R) && !bitcon(fn, a1)))
		return 0;
	memset(&z, 0, sizeof z);
	z.type = CBits;
	l = &fn->con[a0.val];
	r = req(a1, R) ? &z : &fn->con[a1.val];
	if (foldint(&c, i->op, i->cls == Kl, l, r) || c.type != CBits)
		return 0;
	if (i->cls == Kw)
		c.bits.i &= 0xffffffff;
	*pr = getcon(c.bits.i, fn);
	return 1;
}

/* the value a copy stands for: a constant, or a temporary of its class */
static Ref
look(Ref *val, Ref r)
{
	int n;

	for (n=0; n<16 && rtype(r) == RTmp && r.val >= Tmp0
	&& !req(val[r.val], R); n++)
		r = val[r.val];
	return r;
}

static int
effects(Ins *i)
{
	if (isload(i->op) || isalloc(i->op))
		return 0;
	switch (i->op) {
	case Onop: return 0;
	case Odiv: case Orem: case Oudiv: case Ourem:
		/* may trap; the same as gvn: kept */
		return KBASE(i->cls) == 0;
	}
	return pinned(i);
}

/* a value of type src where dst is expected would fail verify_sigil_ssa() */
static int
untyped(SigilType *src, SigilType *dst)
{
	return (sigil_type_is_address(src) || sigil_type_is_address(dst))
		&& !sigil_value_compatible(src, dst);
}

/* is argument m of i the address of an access that says what it accesses?
 * C's aliasing rule goes by that type (licm.c, acctype) */
static int
typedaddr(Ins *i, int m)
{
	return ((isload(i->op) && m == 0) || (isstore(i->op) && m == 1))
		&& i->sigil_arg_ty[m];
}

/* copies, constants, dead code; ssa form and use info on entry and exit */
static int
tidy(Fn *fn, int late)
{
	Blk *b;
	Ins *i, *d;
	Phi *p, **pp;
	Tmp *t;
	Ref *val, r;
	char *live;
	uint n, k, nw, *wl;
	int m, chg, any, nt, par, keep;
	int64_t v;

	/* late (main.c, abiregs): a wide constant keeps the register the
	 * passes before chose for it, perhaps outside a loop */
#define PROPCON(r) (!late || (uint64_t)fn->con[(r).val].bits.i < 4096)
	any = 0;
	nt = fn->ntmp;
	val = emalloc(nt * sizeof val[0]);
	for (k=0; k<nt; k++)
		val[k] = R;
	do {
		chg = 0;
		for (n=0; n<fn->nblk; n++) {
			b = fn->rpo[n];
			for (p=b->phi; p; p=p->link) {
				if (!req(val[p->to.val], R))
					continue;
				/* every argument the same value (or itself) */
				r = R;
				for (k=0; k<p->narg; k++) {
					p->arg[k] = look(val, p->arg[k]);
					if (req(p->arg[k], p->to) || req(p->arg[k], r))
						continue;
					if (!req(r, R))
						break;
					r = p->arg[k];
				}
				if (k == p->narg && !req(r, R)
				&& (rtype(r) != RCon
				 || (fn->con[r.val].type == CBits && PROPCON(r)))
				&& (rtype(r) != RTmp || fn->tmp[r.val].cls == p->cls)) {
					val[p->to.val] = r;
					chg = 1;
				}
			}
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				for (m=0; m<2; m++) {
					r = look(val, i->arg[m]);
					if (!req(r, i->arg[m])) {
						keep = typedaddr(i, m);
						/* the copy that made it an address stays */
						if (keep && (rtype(r) != RTmp || untyped(
						fn->tmp[r.val].sigil_ty, i->sigil_arg_ty[m])))
							continue;
						i->arg[m] = r;
						/* a vector's width is in its type */
						if (!isqop(i->op) && !keep)
							i->sigil_arg_ty[m] = NULL;
						any = 1;
					}
				}
				/* a select on a constant is one of its values (no
				 * target has the constant as the condition) */
				if (i->op == Osel0 && isconbits(fn, i->arg[0], &v)) {
					for (d=i+1; d<&b->ins[b->nins] && d->op == Osel1; d++) {
						m = !(v & 0xffffffff);
						d->op = Ocopy;
						d->arg[0] = d->arg[m];
						d->sigil_arg_ty[0] = d->sigil_arg_ty[m];
						d->arg[1] = R;
						d->sigil_arg_ty[1] = NULL;
					}
					*i = (Ins){.op = Onop};
					chg = any = 1;
					continue;
				}
				if (rtype(i->to) != RTmp || i->to.val < Tmp0
				|| !req(val[i->to.val], R))
					continue;
				if (i->op == Ocopy) {
					r = i->arg[0];
					if (rtype(r) == RCon
					? fn->con[r.val].type == CBits && KBASE(i->cls) == 0
					  && PROPCON(r)
					: rtype(r) == RTmp && r.val >= Tmp0
					  && fn->tmp[r.val].cls == i->cls) {
						if (i->cls == Kw && rtype(r) == RCon)
							r = getcon(fn->con[r.val].bits.i & 0xffffffff, fn);
						val[i->to.val] = r;
						chg = 1;
					}
				} else if (foldins(fn, i, i->arg[0], i->arg[1], &r)
				&& PROPCON(r)) {
					val[i->to.val] = r;
					chg = 1;
				}
			}
			b->jmp.arg = look(val, b->jmp.arg);
			if (b->jmp.type == Jjnz && isconbits(fn, b->jmp.arg, &v)) {
				if (!(v & 0xffffffff))
					b->s1 = b->s2;
				b->s2 = 0;
				b->jmp.type = Jjmp;
				b->jmp.arg = R;
				chg = any = 1;
			}
		}
		if (chg) {
			any = 1;
			fillcfg(fn);
		}
	} while (chg);
	free(val);

	/* what is used, from the instructions with effects back */
	if (any)
		filluse(fn);
	live = emalloc(nt);
	memset(live, 0, nt);
	wl = emalloc(nt * sizeof wl[0]);
	nw = 0;
#define MARK(r) \
	if (rtype(r) == RTmp && (r).val >= Tmp0 && !live[(r).val]) { \
		live[(r).val] = 1; \
		wl[nw++] = (r).val; \
	}
	for (b=fn->start; b; b=b->link) {
		MARK(b->jmp.arg)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (req(i->to, R) || isreg(i->to) || effects(i)) {
				MARK(i->to)
				MARK(i->arg[0])
				MARK(i->arg[1])
			}
	}
	while (nw) {
		t = &fn->tmp[wl[--nw]];
		if (t->def) {
			MARK(t->def->arg[0])
			MARK(t->def->arg[1])
		} else if (t->ndef && t->bid < fn->nblk)
			for (p=fn->rpo[t->bid]->phi; p; p=p->link)
				if (p->to.val == (uint)(t - fn->tmp))
					for (k=0; k<p->narg; k++)
						MARK(p->arg[k])
	}
	for (b=fn->start; b; b=b->link) {
		for (pp=&b->phi; (p=*pp);)
			if (!live[p->to.val]) {
				*pp = p->link;
				any = 1;
			} else
				pp = &p->link;
		k = 0;
		par = b == fn->start;
		for (n=0; n<b->nins; n++) {
			i = &b->ins[n];
			/* a register nobody reads is still taken: `copy R0`, and
			 * a parameter keeps its name (rega.c, the entry block) */
			if (i->op == Ocall)
				par = 0;
			if (i->op == Ocopy && isreg(i->arg[0])
			&& rtype(i->to) == RTmp && i->to.val >= Tmp0
			&& !live[i->to.val]) {
				if (par)
					live[i->to.val] = 1;
				else
					i->to = R;
				any |= !par;
			}
			if (i->op == Onop || (rtype(i->to) == RTmp
			&& i->to.val >= Tmp0 && !live[i->to.val]))
				continue;
			if (k != n)
				b->ins[k] = *i;
			k++;
		}
		any |= k != b->nins;
		b->nins = k;
	}
	free(live);
	free(wl);
#undef PROPCON
#undef MARK
	if (any)
		filluse(fn);
	return any;
}

/* a block whose only predecessor jumps to it becomes its tail */
static void
merge(Fn *fn)
{
	Blk *b, *s;
	Phi *p;
	Ins cp;
	uint n, k;
	int any;

	any = 0;
	for (n=0; n<fn->nblk; n++) {
		b = fn->rpo[n];
		if (b->id == -1u)
			continue;
		while (b->jmp.type == Jjmp && (s=b->s1) != b && s->npred == 1
		&& s != fn->start && s->id != -1u) {
			for (p=s->phi; p; p=p->link) {
				memset(&cp, 0, sizeof cp);
				cp.op = Ocopy;
				cp.cls = p->cls;
				cp.to = p->to;
				cp.arg[0] = p->arg[0];
				cp.sigil_ty = p->sigil_ty;
				addins(&b->ins, &b->nins, &cp);
			}
			addbins(&b->ins, &b->nins, s);
			b->jmp = s->jmp;
			b->s1 = s->s1;
			b->s2 = s->s2;
			b->sw = s->sw;
			b->nsw = s->nsw;
			s->id = -1u;
			s->s1 = s->s2 = 0;
			s->nsw = 0;
			s->nins = 0;
			s->phi = 0;
			s->jmp.type = Jhlt;
			s->jmp.arg = R;
			for (Blk *a=fn->start; a; a=a->link)
				for (p=a->phi; p; p=p->link)
					for (k=0; k<p->narg; k++)
						if (p->blk[k] == s)
							p->blk[k] = b;
			any = 1;
		}
	}
	if (any) {
		fillcfg(fn);
		filluse(fn);
	}
}

/* what r is a copy of; tidy() has not run yet when threadable() asks. Not
 * through a copy that cuts a value to 32 bits: that is another value */
static Ref
source(Fn *fn, Ref r)
{
	Tmp *t;
	Ref a;
	int n;

	for (n=0; n<16 && rtype(r) == RTmp && r.val >= Tmp0; n++) {
		t = &fn->tmp[r.val];
		if (t->ndef != 1 || !t->def || t->def->op != Ocopy
		|| !req(t->def->to, r))
			break;
		a = t->def->arg[0];
		if (rtype(a) == RTmp
		? a.val < Tmp0 || fn->tmp[a.val].cls != t->cls
		: !bitcon(fn, a) || (t->cls == Kw
		  && fn->con[a.val].bits.i != (fn->con[a.val].bits.i & 0xffffffff)))
			break;
		r = a;
	}
	return r;
}

/* r is 0 or 1 */
static int
truth(Fn *fn, Ref r)
{
	Ins *i;

	if (fn->tmp[r.val].ndef != 1 || !(i = fn->tmp[r.val].def) || !req(i->to, r))
		return 0;
	return INRANGE(i->op, Ocmpw, Ocmpd1)
		|| (i->op == Oand && bitcon(fn, i->arg[1])
		    && fn->con[i->arg[1].val].bits.i == 1);
}

/* the branch b takes when entered from its k'th phi argument's block: 1, 0,
 * or -1 when that does not decide it */
static int
decided(Fn *fn, Blk *b, Blk *pred, Ref *kv)
{
	Phi *p;
	Ins *i;
	Ref a[2], r;
	int m;

	for (p=b->phi; p; p=p->link) {
		r = source(fn, phiarg(p, pred));
		/* `a || b`: the phi of a itself, which was just tested */
		if (rtype(r) == RTmp && pred->jmp.type == Jjnz
		&& req(r, source(fn, pred->jmp.arg)) && pred->s1 != pred->s2) {
			if (pred->s2 == b)
				r = getcon(0, fn);
			else if (truth(fn, r))
				r = getcon(1, fn);
		}
		kv[p->to.val] = bitcon(fn, r) ? r : R;
	}
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		if (rtype(i->to) != RTmp || i->to.val < Tmp0)
			continue;
		kv[i->to.val] = R;
		for (m=0; m<2; m++) {
			a[m] = source(fn, i->arg[m]);
			if (rtype(a[m]) == RTmp && a[m].val >= Tmp0
			&& fn->tmp[a[m].val].bid == b->id
			&& !req(kv[a[m].val], R))
				a[m] = kv[a[m].val];
		}
		if (i->op == Ocopy && bitcon(fn, a[0]) && KBASE(i->cls) == 0)
			kv[i->to.val] = a[0];
		else if (foldins(fn, i, a[0], a[1], &r))
			kv[i->to.val] = r;
	}
	r = source(fn, b->jmp.arg);
	if (rtype(r) == RTmp && fn->tmp[r.val].bid == b->id)
		r = kv[r.val];
	if (!bitcon(fn, r))
		return -1;
	return (fn->con[r.val].bits.i & 0xffffffff) != 0;
}

/* does a loop begin at b? One more way in, or back, and the loop passes no
 * longer find the one block before it, or its one latch */
static int
isheader(Blk *b)
{
	uint k;

	for (k=0; k<b->npred; k++)
		if (b->pred[k]->id >= b->id)
			return 1;
	return 0;
}

/* the branch a copy of b for its predecessor q may take, or -1 */
static int
threads(Fn *fn, Blk *b, Blk *q, Ref *kv)
{
	int t;

	t = decided(fn, b, q, kv);
	return t >= 0 && isheader(t ? b->s1 : b->s2) ? -1 : t;
}

static int
cloneable(Fn *fn, Blk *b)
{
	Ins *i;
	uint n;

	if (b == fn->start || !b->phi || b->jmp.type != Jjnz || b->npred < 2
	|| b->s1 == b->s2 || b->s1 == b || b->s2 == b)
		return 0;
	/* not a loop's header: its test stays where the loop passes look */
	if (isheader(b))
		return 0;
	n = 0;
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		if (i->op == Ocall || i->op == Ocallhi || isarg(i->op)
		|| isalloc(i->op) || i->op == Osyscall || i->op == Osysarg
		|| i->op == Oblit0 || i->op == Oblit1 || isreg(i->to))
			return 0;
		if (i->op != Ocopy && i->op != Onop && ++n > MaxClone)
			return 0;
	}
	return 1;
}

static void
repsucc(Blk *b, Blk *from, Blk *to)
{
	uint k;

	if (b->s1 == from)
		b->s1 = to;
	if (b->s2 == from)
		b->s2 = to;
	for (k=0; k<b->nsw; k++)
		if (b->sw[k] == from)
			b->sw[k] = to;
}

static uint nclone;

/* give each predecessor pr[k] of b that decides its branch (tk[k]) a copy */
static void
thread(Fn *fn, Blk *b, Blk **pr, int *tk, uint npr, char *busy, uint nblk)
{
	Blk *n, *s, *q, *a;
	Phi *p, *nextp;
	Ins cp, *i;
	Ref in, f, *fresh;
	uint k, m, nphi, ncp, nown;
	Ins *cps;
	int bit;

	/* what b tests is known in a copy: 0, or 1 where that is all it can be */
	bit = rtype(b->jmp.arg) == RTmp && fn->tmp[b->jmp.arg.val].cls == Kw
		&& fn->tmp[b->jmp.arg.val].bid == b->id;
	if (bit && truth(fn, b->jmp.arg))
		bit = 2;

	/* the phis: a fresh temporary set in every predecessor */
	nphi = 0;
	for (p=b->phi; p; p=p->link)
		nphi++;
	cps = emalloc((nphi + 1) * sizeof cps[0]);
	ncp = 0;
	for (p=b->phi; p; p=nextp) {
		nextp = p->link;
		in = newtmp("jt", p->cls, fn);
		fn->tmp[in.val].unssa = 1;
		for (k=0; k<p->narg; k++) {
			memset(&cp, 0, sizeof cp);
			cp.op = Ocopy;
			cp.cls = p->cls;
			cp.to = in;
			cp.arg[0] = p->arg[k];
			cp.sigil_ty = p->sigil_ty;
			addins(&p->blk[k]->ins, &p->blk[k]->nins, &cp);
		}
		memset(&cp, 0, sizeof cp);
		cp.op = Ocopy;
		cp.cls = p->cls;
		cp.to = p->to;
		cp.arg[0] = in;
		cp.sigil_ty = p->sigil_ty;
		cps[ncp++] = cp;
	}
	b->phi = 0;
	i = vnew(b->nins + ncp, sizeof(Ins), PFn);
	memcpy(i, cps, ncp * sizeof(Ins));
	memcpy(i + ncp, b->ins, b->nins * sizeof(Ins));
	idup(b, i, b->nins + ncp);
	free(cps);

	nown = b->nins;
	for (m=0; m<nown; m++)
		if (rtype(b->ins[m].to) == RTmp)
			fn->tmp[b->ins[m].to.val].unssa = 1;
	/* a phi that takes a value of b reads a copy made at the end of its
	 * predecessor: ssa() renames uses in instructions, not in phis */
	for (a=fn->start; a; a=a->link)
		for (p=a->phi; p; p=p->link)
			for (k=0; k<p->narg; k++) {
				if (rtype(p->arg[k]) != RTmp)
					continue;
				for (m=0; m<nown; m++)
					if (req(b->ins[m].to, p->arg[k]))
						break;
				if (m == nown)
					continue;
				f = newtmp("jt", p->cls, fn);
				memset(&cp, 0, sizeof cp);
				cp.op = Ocopy;
				cp.cls = p->cls;
				cp.to = f;
				cp.arg[0] = p->arg[k];
				cp.sigil_ty = p->sigil_ty;
				p->arg[k] = f;
				/* never into b itself: the copies below take it */
				addins(&p->blk[k]->ins, &p->blk[k]->nins, &cp);
				/* it defines a temporary that jthread's tables and
				 * the use info do not have yet: not this round */
				if (p->blk[k]->id < nblk)
					busy[p->blk[k]->id] = 1;
			}

	for (k=0; k<npr; k++) {
		q = pr[k];
		s = tk[k] ? b->s1 : b->s2;
		n = newblk();
		n->name = strf(PFn, "jt.%u", nclone++);
		idup(n, b->ins, b->nins);
		if (bit == 2 || (bit && !tk[k]))
			for (m=0; m<nown; m++) {
				i = &n->ins[m];
				if (!req(i->to, b->jmp.arg))
					continue;
				i->op = Ocopy;
				i->arg[0] = getcon(tk[k], fn);
				i->arg[1] = R;
				i->sigil_arg_ty[0] = i->sigil_arg_ty[1] = NULL;
			}
		n->jmp.type = Jjmp;
		n->jmp.arg = R;
		n->s1 = s;
		/* the copies made for the phis after b (from nown on): each
		 * clone gets its own, or a name nobody reads */
		fresh = emalloc((n->nins - nown + 1) * sizeof fresh[0]);
		for (m=nown; m<n->nins; m++)
			fresh[m-nown] = n->ins[m].to =
				newtmp("jt", n->ins[m].cls, fn);
		n->link = b->link;
		b->link = n;
		fn->nblk++;
		for (p=s->phi; p; p=p->link) {
			m = phiargn(p, b);
			f = p->arg[m];
			for (uint c=nown; c<b->nins; c++)
				if (req(b->ins[c].to, f)) {
					f = fresh[c-nown];
					break;
				}
			vgrow(&p->arg, p->narg + 1);
			vgrow(&p->blk, p->narg + 1);
			p->arg[p->narg] = f;
			p->blk[p->narg++] = n;
		}
		free(fresh);
		repsucc(q, b, n);
	}
}

/* does fn have a block jthread() would clone? For most functions the answer
 * is no, and those keep the shape they have: the cleanup alone does not pay */
int
threadable(Fn *fn)
{
	Blk *b;
	Ref *kv;
	uint n, k;
	int yes;

	yes = 0;
	kv = emalloc(fn->ntmp * sizeof kv[0]);
	for (n=0; n<fn->nblk && !yes; n++) {
		b = fn->rpo[n];
		if (!cloneable(fn, b))
			continue;
		for (k=0; k<b->npred && !yes; k++)
			yes = threads(fn, b, b->pred[k], kv) >= 0;
	}
	free(kv);
	return yes;
}

/* requires ssa form, cfg and use info; keeps them */
void
jthread(Fn *fn)
{
	Blk *b, **pr, *q;
	Ref *kv;
	char *busy;
	int *tk, t, any, round, nt;
	uint n, k, npr, nblk;

	tidy(fn, 0);
	merge(fn);
	for (round=0; round<MaxRound; round++) {
		any = 0;
		nt = fn->ntmp;
		nblk = fn->nblk;
		kv = emalloc(nt * sizeof kv[0]);
		busy = emalloc(nblk + 1);
		memset(busy, 0, nblk + 1);
		for (n=0; n<nblk; n++) {
			b = fn->rpo[n];
			if (busy[b->id] || !cloneable(fn, b))
				continue;
			pr = emalloc(b->npred * sizeof pr[0]);
			tk = emalloc(b->npred * sizeof tk[0]);
			npr = 0;
			for (k=0; k<b->npred; k++) {
				q = b->pred[k];
				if (busy[q->id] || (t = threads(fn, b, q, kv)) < 0)
					continue;
				pr[npr] = q;
				tk[npr++] = t;
			}
			/* its neighbours wait for the next round, when the cfg
			 * and the temporaries' blocks are known again */
			for (k=0; k<b->npred && npr; k++)
				if (busy[b->pred[k]->id])
					npr = 0;
			if (npr && !busy[b->s1->id] && !busy[b->s2->id]) {
				thread(fn, b, pr, tk, npr, busy, nblk);
				busy[b->id] = busy[b->s1->id] = busy[b->s2->id] = 1;
				for (k=0; k<b->npred; k++)
					busy[b->pred[k]->id] = 1;
				any = 1;
			}
			free(pr);
			free(tk);
		}
		free(kv);
		free(busy);
		if (!any)
			break;
		fillcfg(fn);
		filluse(fn);
		ssa_again = 1;
		ssa(fn);
		ssa_again = 0;
		filluse(fn);
		tidy(fn, 0);
		merge(fn);
	}
	filldom(fn);
}

/* After inlining, sroa and ssa() ran over a function whose types were
 * verified before: a value one of their untyped copies feeds loses its
 * address type, and so do the operands and phis that expect one. */
void
untype(Fn *fn)
{
	Blk *b;
	Phi *p;
	Ins *i;
	SigilType *ty;
	uint k;
	int m, chg;

	do {
		chg = 0;
		for (b=fn->start; b; b=b->link) {
			for (p=b->phi; p; p=p->link) {
				if (!p->sigil_ty && !fn->tmp[p->to.val].sigil_ty)
					continue;
				ty = fn->tmp[p->to.val].sigil_ty;
				if (p->sigil_ty && ty && sigil_type_equal(ty, p->sigil_ty)) {
					for (k=0; k<p->narg; k++)
						if (rtype(p->arg[k]) == RTmp
						&& untyped(fn->tmp[p->arg[k].val].sigil_ty, ty))
							break;
					if (k == p->narg)
						continue;
				}
				p->sigil_ty = NULL;
				fn->tmp[p->to.val].sigil_ty = NULL;
				chg = 1;
			}
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (rtype(i->to) == RTmp && i->to.val >= Tmp0) {
					ty = fn->tmp[i->to.val].sigil_ty;
					if ((ty || i->sigil_ty) && (!ty || !i->sigil_ty
					|| !sigil_type_equal(ty, i->sigil_ty))) {
						fn->tmp[i->to.val].sigil_ty = NULL;
						i->sigil_ty = NULL;
						chg = 1;
					}
				}
				for (m=0; m<2; m++) {
					if (!i->sigil_arg_ty[m] || rtype(i->arg[m]) != RTmp)
						continue;
					ty = fn->tmp[i->arg[m].val].sigil_ty;
					if (sigil_type_is_address(i->sigil_arg_ty[m])
					&& untyped(ty, i->sigil_arg_ty[m])) {
						i->sigil_arg_ty[m] = NULL;
						chg = 1;
					}
				}
			}
		}
	} while (chg);
}

/* after the ABI lowering: the same cleanup of what abiregs promoted */
void
latetidy(Fn *fn)
{
	fillcfg(fn);
	filluse(fn);
	tidy(fn, 1);
}
