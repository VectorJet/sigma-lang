#include "all.h"
#include "sigil.h"
#include <stdarg.h>

void
adduse(Tmp *tmp, int ty, Blk *b, ...)
{
	Use *u;
	int n;
	va_list ap;

	if (!tmp->use)
		return;
	va_start(ap, b);
	n = tmp->nuse;
	vgrow(&tmp->use, ++tmp->nuse);
	u = &tmp->use[n];
	u->type = ty;
	u->bid = b->id;
	switch (ty) {
	case UPhi:
		u->u.phi = va_arg(ap, Phi *);
		break;
	case UIns:
		u->u.ins = va_arg(ap, Ins *);
		break;
	case UJmp:
		break;
	default:
		die("unreachable");
	}
	va_end(ap);
}

/* adduse without the varargs: a use array's capacity is a power of two
 * at least VMin (vnew/vgrow round up, and it never shrinks), so it can
 * be full only when the count is a power of two */
static inline Use *
nextuse(Tmp *tmp)
{
	uint n;

	n = tmp->nuse;
	if (n >= 2 && (n & (n - 1)) == 0) /* 2: VMin */
		vgrow(&tmp->use, n + 1);
	tmp->nuse = n + 1;
	return &tmp->use[n];
}

/* the width of what each operation makes, looked up for every instruction
 * every time (a word one of class w is full) */
static uchar opwidth[NOp];

static void
fillopwidth(void)
{
	int op, w, x;

	for (op=0; op<NOp; op++) {
		w = WFull;
		if (isparbh(op))
			w = Wsb + (op - Oparsb);
		if (isload(op) && op != Oload)
			w = Wsb + (op - Oloadsb);
		if (isext(op))
			w = Wsb + (op - Oextsb);
		if (iscmp(op, &x, &x))
			w = Wub;
		opwidth[op] = w;
	}
}

/* fill usage, width, phi, and class information
 * must not change .visit fields
 */
void
filluse(Fn *fn)
{
	Blk *b;
	Phi *p;
	Ins *i;
	int m, t, tp, w;
	uint a;
	Tmp *tmp;

	if (!opwidth[Oextub])
		fillopwidth();
	tmp = fn->tmp;
	for (t=Tmp0; t<fn->ntmp; t++) {
		tmp[t].def = 0;
		tmp[t].bid = -1u;
		tmp[t].ndef = 0;
		tmp[t].nuse = 0;
		tmp[t].cls = 0;
		tmp[t].phi = 0;
		tmp[t].width = WFull;
		if (tmp[t].use == 0)
			tmp[t].use = vnew(0, sizeof(Use), PFn);
	}
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			assert(rtype(p->to) == RTmp);
			tp = p->to.val;
			tmp[tp].bid = b->id;
			tmp[tp].ndef++;
			tmp[tp].cls = p->cls;
			tp = phicls(tp, fn->tmp);
			for (a=0; a<p->narg; a++)
				if (rtype(p->arg[a]) == RTmp) {
					t = p->arg[a].val;
					if (tmp[t].use) {
						Use *u = nextuse(&tmp[t]);
						u->type = UPhi;
						u->bid = b->id;
						u->u.phi = p;
					}
					t = phicls(t, fn->tmp);
					if (t != tp)
						tmp[t].phi = tp;
				}
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (!req(i->to, R)) {
				assert(rtype(i->to) == RTmp);
				w = opwidth[i->op];
				if (w == Wsw || w == Wuw)
				if (i->cls == Kw)
					w = WFull;
				t = i->to.val;
				tmp[t].width = w;
				tmp[t].def = i;
				tmp[t].bid = b->id;
				tmp[t].ndef++;
				tmp[t].cls = i->cls;
			}
			for (m=0; m<2; m++)
				if (rtype(i->arg[m]) == RTmp) {
					t = i->arg[m].val;
					if (tmp[t].use) {
						Use *u = nextuse(&tmp[t]);
						u->type = UIns;
						u->bid = b->id;
						u->u.ins = i;
					}
				}
			/* arm64 isel's vector multiply-add: one register for the
			 * sum and its addend (fmla adds in place) */
			if (i->contract == MulFuse && isqop(i->op) && i+1 < &b->ins[b->nins]
			&& rtype(i[1].to) == RTmp) {
				Ref ad = req(i[1].arg[0], i->to) ? i[1].arg[1] : i[1].arg[0];
				if (rtype(ad) == RTmp) {
					t = phicls(ad.val, tmp);
					tp = phicls(i[1].to.val, tmp);
					if (t != tp && ad.val >= Tmp0 && tp >= Tmp0)
						tmp[tp].phi = t;
				}
			}
		}
		if (rtype(b->jmp.arg) == RTmp)
			adduse(&tmp[b->jmp.arg.val], UJmp, b);
	}
}

static Ref
refindex(int t, SigilType *ty, Fn *fn)
{
	Ref r = newtmp(fn->tmp[t].name, fn->tmp[t].cls, fn);
	fn->tmp[r.val].sigil_ty = ty;
	return r;
}

static int
type_is_address(SigilType *ty)
{
	ty = sigil_unalias(ty);
	return ty && (ty->kind == STY_PTR || sigil_is_mem(ty));
}

/* set while ssa() runs again over a function verified already (main.c,
 * after inlining): a copy made here has no source type to check */
int ssa_again;

/* An automatically inserted phi has no source annotation. Derive its type
 * from every pre-SSA definition of the source temporary. */
static SigilType *
phi_type(int t, Fn *fn)
{
	Blk *b;
	Phi *p;
	Ins *i;
	SigilType *ty = NULL, *next, *joined;
	int seen = 0, missing = 0, ncon = 0;

	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			if (req(p->to, TMP(t))) {
				if (!p->sigil_ty) {
					missing = 1;
					continue;
				}
				next = p->sigil_ty;
				if (!seen++)
					ty = next;
				else {
					joined = sigil_type_join(ty, next);
					if (!joined) {
						if (!ssa_again && (type_is_address(ty) || type_is_address(next)))
							verr(STypeMismatch,
								"incompatible types reach SSA phi for %%%s",
								fn->tmp[t].name);
						missing = 1;
					} else
						ty = joined;
				}
			}
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (req(i->to, TMP(t))) {
				if (!i->sigil_ty) {
					/* a constant (sroa's piece of a memset slot: 0)
					 * takes the type of the others, below */
					if (i->op == Ocopy && rtype(i->arg[0]) == RCon)
						ncon++;
					else
						missing = 1;
					continue;
				}
				next = i->sigil_ty;
				if (!seen++)
					ty = next;
				else {
					joined = sigil_type_join(ty, next);
					if (!joined) {
						if (!ssa_again && (type_is_address(ty) || type_is_address(next)))
							verr(STypeMismatch,
								"incompatible types reach SSA phi for %%%s",
								fn->tmp[t].name);
						missing = 1;
					} else
						ty = joined;
				}
			}
	}
	if (ncon && !missing && seen && type_is_address(ty))
		for (b=fn->start; b; b=b->link)
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				if (req(i->to, TMP(t)) && !i->sigil_ty
				&& i->op == Ocopy && rtype(i->arg[0]) == RCon)
					i->sigil_ty = ty;
	if (ncon && !seen)
		missing = 1;
	if (missing && !ssa_again && type_is_address(ty))
		verr(STypeMismatch,
			"cannot verify pointer type at SSA phi for %%%s: "
			"at least one incoming definition has no type metadata",
			fn->tmp[t].name);
	return missing ? NULL : ty;
}

static void
phiins(Fn *fn)
{
	BSet u[1], defs[1];
	Blk *a, *b, **blist, **be, **bp, **db;
	Ins *i;
	Phi *p;
	Use *use;
	Ref r;
	int t, nt, ok, renamed;
	uint n, defb, *dstart, *dn, j;
	short k;

	bsinit(u, fn->nblk);
	bsinit(defs, fn->nblk);
	blist = emalloc(fn->nblk * sizeof blist[0]);
	be = &blist[fn->nblk];
	nt = fn->ntmp;
	/* the blocks defining each temp, in block order: renaming and the
	 * phi worklist only need those, where scanning every block for every
	 * temp is quadratic in a large function (sroa.c makes many temps) */
	dstart = emalloc((nt + 1) * sizeof dstart[0]);
	dn = emalloc(nt * sizeof dn[0]);
	memset(dn, 0, nt * sizeof dn[0]);
	/* ssa() runs again after other passes used visit (ssa_again) */
	for (t=0; t<nt; t++)
		fn->tmp[t].visit = 0;
	for (b=fn->start; b; b=b->link) {
		b->visit = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && i->to.val >= Tmp0
			&& i->to.val < (uint)nt && fn->tmp[i->to.val].visit != b->id + 1) {
				fn->tmp[i->to.val].visit = b->id + 1;
				dn[i->to.val]++;
			}
	}
	dstart[0] = 0;
	for (t=0; t<nt; t++)
		dstart[t+1] = dstart[t] + dn[t];
	db = emalloc((dstart[nt] + 1) * sizeof db[0]);
	memset(dn, 0, nt * sizeof dn[0]);
	for (t=0; t<nt; t++)
		fn->tmp[t].visit = 0;
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && i->to.val >= Tmp0
			&& i->to.val < (uint)nt && fn->tmp[i->to.val].visit != b->id + 1) {
				fn->tmp[i->to.val].visit = b->id + 1;
				db[dstart[i->to.val] + dn[i->to.val]++] = b;
			}
	for (t=0; t<nt; t++)
		fn->tmp[t].visit = 0;

	for (t=Tmp0; t<nt; t++) {
		fn->tmp[t].visit = 0;
		if (ssa_again ? !fn->tmp[t].unssa : fn->tmp[t].phi != 0)
			continue;
		fn->tmp[t].unssa = 0;
		if (fn->tmp[t].ndef == 1) {
			ok = 1;
			defb = fn->tmp[t].bid;
			use = fn->tmp[t].use;
			for (n=fn->tmp[t].nuse; n--; use++)
				ok &= use->bid == defb;
			if ((ok && (defb >= fn->nblk || !bshas(fn->rpo[defb]->in, t)))
			|| (defb == fn->start->id && !bshas(fn->start->in, t)))
				continue;
		}
		bszero(u);
		k = Kx;
		bp = be;
		renamed = 0;
		for (j=dstart[t]; j<dstart[t+1]; j++) {
			b = db[j];
			r = R;
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (!req(r, R)) {
					if (req(i->arg[0], TMP(t)))
						i->arg[0] = r;
					if (req(i->arg[1], TMP(t)))
						i->arg[1] = r;
				}
				if (req(i->to, TMP(t))) {
					if (!bshas(b->out, t)) {
						r = refindex(t, i->sigil_ty, fn);
						i->to = r;
						renamed = 1;
					} else {
						if (!bshas(u, b->id)) {
							bsset(u, b->id);
							*--bp = b;
						}
						if (clsmerge(&k, i->cls))
							die("invalid input");
					}
				}
			}
			if (!req(r, R) && req(b->jmp.arg, TMP(t)))
				b->jmp.arg = r;
		}
		bscopy(defs, u);
		if (bp == be && renamed)
			fn->tmp[t].visit = t;
		while (bp != be) {
			fn->tmp[t].visit = t;
			b = *bp++;
			bsclr(u, b->id);
			for (n=0; n<b->nfron; n++) {
				a = b->fron[n];
				/* first visit for this temp: the stamp is t */
				if (a->visit != (uint)t) {
					a->visit = t;
					if (bshas(a->in, t)) {
						p = alloc(sizeof *p);
						p->cls = k;
						p->to = TMP(t);
						p->sigil_ty = phi_type(t, fn);
						p->link = a->phi;
						p->arg = vnew(0, sizeof p->arg[0], PFn);
						p->blk = vnew(0, sizeof p->blk[0], PFn);
						a->phi = p;
						if (!bshas(defs, a->id))
						if (!bshas(u, a->id)) {
							bsset(u, a->id);
							*--bp = a;
						}
					}
				}
			}
		}
	}
	for (b=fn->start; b; b=b->link)
		b->visit = 0;
	free(dstart);
	free(dn);
	free(db);
	free(blist);
}

typedef struct Name Name;
struct Name {
	Ref r;
	Blk *b;
	Name *up;
};

static Name *namel;

static Name *
nnew(Ref r, Blk *b, Name *up)
{
	Name *n;

	if (namel) {
		n = namel;
		namel = n->up;
	} else
		/* could use alloc, here
		 * but namel should be reset
		 */
		n = emalloc(sizeof *n);
	n->r = r;
	n->b = b;
	n->up = up;
	return n;
}

static void
nfree(Name *n)
{
	n->up = namel;
	namel = n;
}

static void
rendef(Ref *r, SigilType *ty, Blk *b, Name **stk, Fn *fn)
{
	Ref r1;
	int t;

	t = r->val;
	if (req(*r, R))
		return;
	if (!fn->tmp[t].visit) {
		if (ty)
			fn->tmp[t].sigil_ty = ty;
		return;
	}
	r1 = refindex(t, ty, fn);
	fn->tmp[r1.val].visit = t;
	stk[t] = nnew(r1, b, stk[t]);
	*r = r1;
}

static Ref
getstk(int t, Blk *b, Name **stk)
{
	Name *n, *n1;

	n = stk[t];
	while (n && !dom(n->b, b)) {
		n1 = n;
		n = n->up;
		nfree(n1);
	}
	stk[t] = n;
	if (!n) {
		/* uh, oh, warn. A piece of a slot (ssa_again) nobody wrote: the
		 * padding of an aggregate, best as a zero that folds away */
		return ssa_again ? CON_Z : UNDEF;
	} else
		return n->r;
}

static void
renblk(Blk *b, Name **stk, Fn *fn)
{
	Phi *p;
	Ins *i;
	Blk *s, **ps, *succ[3];
	int t, m;

	for (p=b->phi; p; p=p->link)
		rendef(&p->to, p->sigil_ty, b, stk, fn);
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		for (m=0; m<2; m++) {
			t = i->arg[m].val;
			if (rtype(i->arg[m]) == RTmp)
			if (fn->tmp[t].visit)
				i->arg[m] = getstk(t, b, stk);
		}
		rendef(&i->to, i->sigil_ty, b, stk, fn);
	}
	t = b->jmp.arg.val;
	if (rtype(b->jmp.arg) == RTmp)
	if (fn->tmp[t].visit)
		b->jmp.arg = getstk(t, b, stk);
	succ[0] = b->s1;
	succ[1] = b->s2 == b->s1 ? 0 : b->s2;
	succ[2] = 0;
	for (ps=succ; (s=*ps); ps++)
		for (p=s->phi; p; p=p->link) {
			t = p->to.val;
			if ((t=fn->tmp[t].visit)) {
				m = p->narg++;
				vgrow(&p->arg, p->narg);
				vgrow(&p->blk, p->narg);
				p->arg[m] = getstk(t, b, stk);
				p->blk[m] = b;
			}
		}
	for (s=b->dom; s; s=s->dlink)
		renblk(s, stk, fn);
}

/* require rpo and use */
void
ssa(Fn *fn)
{
	Name **stk, *n;
	int d, nt;
	Blk *b, *b1;

	nt = fn->ntmp;
	stk = emalloc(nt * sizeof stk[0]);
	d = debug['L'];
	debug['L'] = 0;
	filldom(fn);
	if (debug['N']) {
		fprintf(stderr, "\n> Dominators:\n");
		for (b1=fn->start; b1; b1=b1->link) {
			if (!b1->dom)
				continue;
			fprintf(stderr, "%10s:", b1->name);
			for (b=b1->dom; b; b=b->dlink)
				fprintf(stderr, " %s", b->name);
			fprintf(stderr, "\n");
		}
	}
	fillfron(fn);
	/* again: only what is no longer in ssa form (unssa), as LLVM's
	 * PromoteMemToReg does for the slots it promotes */
	if (ssa_again)
		livesome(fn);
	else
		filllive(fn);
	phiins(fn);
	renblk(fn->start, stk, fn);
	while (nt--)
		while ((n=stk[nt])) {
			stk[nt] = n->up;
			nfree(n);
		}
	debug['L'] = d;
	free(stk);
	if (debug['N']) {
		fprintf(stderr, "\n> After SSA construction:\n");
		printfn(fn, stderr);
	}
}

static int
phicheck(Phi *p, Blk *b, Ref t)
{
	Blk *b1;
	uint n;

	for (n=0; n<p->narg; n++)
		if (req(p->arg[n], t)) {
			b1 = p->blk[n];
			if (b1 != b && !sdom(b, b1))
				return 1;
		}
	return 0;
}

/* require use and ssa */
void
ssacheck(Fn *fn)
{
	Tmp *t;
	Ins *i;
	Phi *p;
	Use *u;
	Blk *b, *bu;
	Ref r;

	for (t=&fn->tmp[Tmp0]; t-fn->tmp < fn->ntmp; t++) {
		if (t->ndef > 1)
			err("ssa temporary %%%s defined more than once",
				t->name);
		if (t->nuse > 0 && t->ndef == 0) {
			bu = fn->rpo[t->use[0].bid];
			goto Err;
		}
	}
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			r = p->to;
			t = &fn->tmp[r.val];
			for (u=t->use; u<&t->use[t->nuse]; u++) {
				bu = fn->rpo[u->bid];
				if (u->type == UPhi) {
					if (phicheck(u->u.phi, b, r))
						goto Err;
				} else
					if (bu != b && !sdom(b, bu))
						goto Err;
			}
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (rtype(i->to) != RTmp)
				continue;
			r = i->to;
			t = &fn->tmp[r.val];
			for (u=t->use; u<&t->use[t->nuse]; u++) {
				bu = fn->rpo[u->bid];
				if (u->type == UPhi) {
					if (phicheck(u->u.phi, b, r))
						goto Err;
				} else {
					if (bu == b) {
						if (u->type == UIns)
							if (u->u.ins <= i)
								goto Err;
					} else
						if (!sdom(b, bu))
							goto Err;
				}
			}
		}
	}
	return;
Err:
	if (t->visit)
		die("%%%s violates ssa invariant", t->name);
	else
		err("ssa temporary %%%s is used undefined in @%s",
			t->name, bu->name);
}
