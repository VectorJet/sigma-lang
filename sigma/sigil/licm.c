#include "all.h"
#include "sigil.h"

/* Loop-invariant code motion, after GCM (which never moves a load).
 *
 * After LLVM's LICM (llvm-project/llvm/lib/Transforms/Scalar/LICM.cpp:
 * canHoistLoad, isSafeToExecuteUnconditionally), cut down to what
 * sigil's loops need. Into the preheader of each natural loop go
 *   - a movable (GCM-unpinned) instruction whose arguments are loop
 *     invariant, and
 *   - a load from an invariant address, when the load is guaranteed to
 *     execute (its block dominates every block that leaves the loop) and
 *     no store in the loop may write what it reads,
 * to a fixpoint, so a hoisted load can make the address of the next one
 * invariant (a->t, then a->t's length...). A loop with a call or any
 * other memory write besides plain stores keeps its loads.
 *
 * May-write is sigil's alias() and, with --strict-aliasing, C's type rule
 * (llvm-project/llvm/lib/Analysis/TypeBasedAliasAnalysis.cpp, much
 * simplified): accesses of different scalar classes (integers of
 * different widths, pointers, f32, f64) never alias; a byte access, an
 * untyped one or a `load/store any` may alias everything. */

int strict_aliasing;

/* Read-only functions, after LLVM's FunctionAttrs (readonly inference,
 * llvm-project/llvm/lib/Transforms/IPO/FunctionAttrs.cpp), cut down to one
 * module seen callees first: a function is read-only when nothing in its
 * body writes memory and every call in it is to itself or to another
 * read-only function. A call to one, with loop-invariant arguments, in a
 * loop that writes no memory, gives the same value every iteration, so
 * licm hoists it (Olden treeadd calls TreeAdd(root) 100 times). */
int licm_calls;       /* licm moves read-only calls only (before inlining) */
static uchar *rofn;   /* interned symbol id -> read-only */
static uint nrofn;

static uint32_t
callee_id(Fn *fn, Ref r)
{
	Con *c;

	if (rtype(r) != RCon)
		return -1u;
	c = &fn->con[r.val];
	if (c->type != CAddr || c->bits.i != 0)
		return -1u;
	return c->sym.id;
}

static int
rocall(Fn *fn, Ins *i)
{
	uint32_t id;

	if (i->op != Ocall || !req(i->arg[1], R))
		return 0;
	id = callee_id(fn, i->arg[0]);
	return id < nrofn && rofn[id];
}

/* before inlining: a read-only call in a loop goes to the preheader
 * while it is still one call (inlined, its recursive calls end up under
 * a branch that no longer runs every iteration) */
void
licm_rocalls(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rocall(fn, i))
				goto found;
	return;
found:
	fillcfg(fn);
	filldom(fn);
	licm_calls = 1;
	licm(fn);
	licm_calls = 0;
}

void
ro_note(Fn *fn)
{
	Blk *b;
	Ins *i;
	uint32_t self, id;

	if (fn->vararg || fn->retty >= 0 || fn->lnk.weak == 2)
		return;
	self = intern(fn->name);
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Ocall) {
				if (!req(i->arg[1], R))
					return;
				id = callee_id(fn, i->arg[0]);
				if (id != self && !(id < nrofn && rofn[id]))
					return;
				continue;
			}
			if (!pinned(i) || isload(i->op) || isarg(i->op)
			|| INRANGE(i->op, Opar, Opare) || i->op == Onop
			|| i->op == Odbgloc)
				continue;
			return;
		}
	if (self >= nrofn) {
		uint n = self + 256;
		rofn = realloc(rofn, n);
		memset(rofn + nrofn, 0, n - nrofn);
		nrofn = n;
	}
	rofn[self] = 1;
}

/* an access's type class for the aliasing rule; 0 aliases everything */
int
acctype(Ins *i)
{
	SigilType *p, *e;
	uint bits;
	int sign;

	if (!strict_aliasing || i->anyalias)
		return 0;
	p = sigil_unalias(i->sigil_arg_ty[isstore(i->op) ? 1 : 0]);
	if (!p || p->kind != STY_PTR)
		return 0;
	e = sigil_unalias(p->u.ptr_elem);
	if (!e)
		return 0;
	switch (e->kind) {
	case STY_PTR: return 1;
	case STY_F32: return 2;
	case STY_F64: return 3;
	case STY_CHAR: return 4 + 32;
	case STY_INT:
		if (!sigil_int_info(e, &bits, &sign) || bits <= 8)
			return 0;
		return 4 + bits;
	default:
		return 0;
	}
}

static int
accsz(Ins *i)
{
	switch (i->op) {
	case Oloadsb: case Oloadub: case Ostoreb: return 1;
	case Oloadsh: case Oloaduh: case Ostoreh: return 2;
	case Oloadsw: case Oloaduw: case Ostorew: case Ostores: return 4;
	case Ostorel: case Ostored: return 8;
	case Oload: return KWIDE(i->cls) ? 8 : 4;
	}
	return 8;
}

/* a pinned instruction that writes no memory a load could read */
static int
harmless(Ins *i)
{
	return isload(i->op) || i->op == Onop || i->op == Odbgloc
		|| isalloc(i->op);
}


typedef struct {
	Fn *fn;
	uchar *in;      /* block id -> in the loop */
	uchar *inv;     /* tmp -> loop invariant (defined outside, or hoisted) */
	Ins **st;       /* the loop's stores */
	uint nst;
	Blk **exit;     /* the loop's blocks with a successor outside it */
	uint nexit;
	Blk *pre;
	Ins *hoist;     /* moved, in order */
	uint nhoist;
} Loop;

static int
invariant(Loop *l, Ref r)
{
	if (rtype(r) == RCon || req(r, R))
		return 1;
	if (rtype(r) != RTmp)
		return 0;
	if (r.val < Tmp0)
		return 0;   /* a register: ABI lowering has not run yet */
	return l->inv[r.val];
}

static int
safe_load(Loop *l, Blk *b, Ins *i)
{
	uint n;
	int d, c, cs;

	if (!invariant(l, i->arg[0]))
		return 0;
	for (n=0; n<l->nexit; n++)
		if (!dom(b, l->exit[n]))
			return 0;
	c = acctype(i);
	for (n=0; n<l->nst; n++) {
		cs = acctype(l->st[n]);
		if (c && cs && c != cs)
			continue;
		if (alias(i->arg[0], 0, accsz(i), l->st[n]->arg[1],
		    accsz(l->st[n]), &d, l->fn) != NoAlias)
			return 0;
	}
	return 1;
}

/* a read-only call and the args before it, to the preheader: it must
 * run each time the loop does (its block dominates every exit) and the
 * loop must write no memory */
static int
safe_call(Loop *l, Blk *b, Ins *i)
{
	Ins *a;
	uint n;

	if (l->nst || !rocall(l->fn, i))
		return 0;
	for (n=0; n<l->nexit; n++)
		if (!dom(b, l->exit[n]))
			return 0;
	for (a=i; a>b->ins && isarg(a[-1].op); a--)
		if (a[-1].op == Oargc || a[-1].op == Oargv || a[-1].op == Oarge
		|| !invariant(l, a[-1].arg[0]))
			return 0;
	return 1;
}

static void
hoist(Loop *l, Ins *i)
{
	vgrow(&l->hoist, ++l->nhoist);
	l->hoist[l->nhoist-1] = *i;
	if (rtype(i->to) == RTmp)
		l->inv[i->to.val] = 1;
	*i = (Ins){.op = Onop};
}

/* the loop headed by h (body: in[]); 1 if anything moved */
static int
doloop(Fn *fn, Blk *h, uchar *in, uchar *inv)
{
	Loop l = {0};
	Blk *b, *p, **ps;
	Ins *i;
	uint n, k, t;
	int changed, any;

	l.fn = fn;
	l.in = in;
	l.inv = inv;
	/* one predecessor outside, which only goes to h */
	for (n=0; n<h->npred; n++) {
		p = h->pred[n];
		if (in[p->id])
			continue;
		if (l.pre)
			return 0;
		l.pre = p;
	}
	if (!l.pre || l.pre->s2 || l.pre->nsw || l.pre->s1 != h
	|| l.pre->jmp.type != Jjmp)
		return 0;

	l.st = vnew(0, sizeof l.st[0], PHeap);
	l.exit = vnew(0, sizeof l.exit[0], PHeap);
	for (b=fn->start; b; b=b->link) {
		if (!in[b->id])
			continue;
		for (k=0; k<NSUCC(b); k++) {
			ps = SUCCP(b, k);
			if (*ps && !in[(*ps)->id]) {
				vgrow(&l.exit, ++l.nexit);
				l.exit[l.nexit-1] = b;
				break;
			}
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (isstore(i->op)) {
				vgrow(&l.st, ++l.nst);
				l.st[l.nst-1] = i;
			} else if (pinned(i) && !harmless(i) && !isarg(i->op)
			&& !rocall(fn, i)) {
				vfree(l.st);
				vfree(l.exit);
				return 0;
			}
		}
	}

	/* invariant: defined outside the loop */
	for (t=Tmp0; t<fn->ntmp; t++)
		inv[t] = fn->tmp[t].bid != -1u && !in[fn->tmp[t].bid];

	l.hoist = vnew(0, sizeof(Ins), PHeap);
	any = 0;
	do {
		changed = 0;
		for (n=0; n<fn->nblk; n++) {
			b = fn->rpo[n];
			if (!in[b->id])
				continue;
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (i->op == Onop || rtype(i->to) != RTmp
				|| i->to.val < Tmp0)
					continue;
				if (licm_calls && i->op != Ocall && i->op != Ocopy)
					continue;
				if (i->op == Ocall) {
					Ins *a;
					if (!safe_call(&l, b, i))
						continue;
					for (a=i; a>b->ins && isarg(a[-1].op); a--)
						;
					for (; a<i; a++)
						hoist(&l, a);
				} else if (isload(i->op)) {
					if (!safe_load(&l, b, i))
						continue;
				} else if (pinned(i) || !invariant(&l, i->arg[0])
				|| !invariant(&l, i->arg[1]))
					continue;
				hoist(&l, i);
				changed = any = 1;
			}
		}
	} while (changed);

	if (any) {
		Ins *ni = vnew(l.pre->nins + l.nhoist, sizeof(Ins), PFn);
		icpy(ni, l.pre->ins, l.pre->nins);
		icpy(ni + l.pre->nins, l.hoist, l.nhoist);
		l.pre->ins = ni;
		l.pre->nins += l.nhoist;
	}
	vfree(l.hoist);
	vfree(l.st);
	vfree(l.exit);
	return any;
}

/* Induction variable widening, after LLVM's IndVarSimplify (WidenIV,
 * llvm-project/llvm/lib/Transforms/Scalar/IndVarSimplify.cpp), for the
 * one shape C's 32-bit loop counters take:
 *
 *     %i =w phi @pre C, @latch %x      C a constant in [0, 2^31)
 *     ... extuw %i (an array index) ...
 *     %x =w add %i, 1
 *     %c =w cultw %x, %n               %n loop invariant
 *     jnz %c, @header, @out            (or csltw: then extsw too)
 *
 * %x <u %n keeps every value %i takes below 2^32 - 1, so %i never wraps
 * and its zero extension is a 64-bit counter %I = phi(C, %I + 1): the
 * extensions become %I and every other use reads %I's low 32 bits (a w
 * instruction does). The 32-bit %i and %x go, and with them the
 * extension each iteration made. With the signed compare, %n <= 2^31 - 1
 * also keeps %i non-negative, where both extensions agree. */
static int
isone(Fn *fn, Ref r)
{
	return rtype(r) == RCon && fn->con[r.val].type == CBits
		&& fn->con[r.val].bits.i == 1;
}

static int
widen(Fn *fn, Blk *h, uchar *in)
{
	Phi *p, **pp;
	Blk *pre, *latch, *b;
	Ins *xd, *cd, *i;
	Tmp *tp, *tx;
	Use *u;
	Ref c, x, P, X;
	uint k, a, n;
	int sgn;
	Con *cc;

	pre = latch = NULL;
	for (k=0; k<h->npred; k++) {
		if (!in[h->pred[k]->id]) {
			if (pre)
				return 0;
			pre = h->pred[k];
		} else if (latch)
			return 0;
		else
			latch = h->pred[k];
	}
	if (!pre || !latch || latch->jmp.type != Jjnz || rtype(latch->jmp.arg) != RTmp)
		return 0;
	/* the latch's test: true stays, false leaves */
	if (!((latch->s1 == h && !in[latch->s2->id])))
		return 0;
	cd = fn->tmp[latch->jmp.arg.val].def;
	if (!cd || fn->tmp[latch->jmp.arg.val].nuse != 1)
		return 0;
	if (cd->op == Ocultw)
		sgn = 0;
	else if (cd->op == Ocsltw)
		sgn = 1;
	else
		return 0;
	if (rtype(cd->arg[1]) == RTmp) {
		if (cd->arg[1].val < Tmp0 || in[fn->tmp[cd->arg[1].val].bid])
			return 0;
	} else if (rtype(cd->arg[1]) != RCon)
		return 0;
	x = cd->arg[0];
	if (rtype(x) != RTmp || x.val < Tmp0)
		return 0;
	tx = &fn->tmp[x.val];
	xd = tx->def;
	if (!xd || xd->op != Oadd || xd->cls != Kw || tx->ndef != 1)
		return 0;

	for (pp=&h->phi; (p=*pp); pp=&p->link) {
		if (p->cls != Kw || p->narg != 2)
			continue;
		c = R;
		for (a=0; a<2; a++)
			if (p->blk[a] == pre)
				c = p->arg[a];
			else if (!req(p->arg[a], x))
				break;
		if (a < 2 || rtype(c) != RCon)
			continue;
		cc = &fn->con[c.val];
		if (cc->type != CBits || cc->bits.i < 0 || cc->bits.i >= (1ll << 31))
			continue;
		/* %x = add %i, 1 */
		if (!((req(xd->arg[0], p->to) && isone(fn, xd->arg[1]))
		|| (req(xd->arg[1], p->to) && isone(fn, xd->arg[0]))))
			continue;
		break;
	}
	if (!p)
		return 0;
	tp = &fn->tmp[p->to.val];
	/* every use is an instruction or the jump: a phi elsewhere would get
	 * an l argument for a w phi */
	for (n=0; n<2; n++) {
		Tmp *t = n ? tx : tp;
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type == UPhi) {
				if (u->u.phi != p)
					return 0;
				continue;
			}
			if (u->type == UIns && u->u.ins->op == Oextsw && !sgn)
				return 0;
		}
	}

	/* a cast keeps the width: it cannot read the l counter as a w */
	for (n=0; n<2; n++) {
		Tmp *t = n ? tx : tp;
		for (u=t->use; u<&t->use[t->nuse]; u++)
			if (u->type == UIns && u->u.ins->op == Ocast)
				return 0;
	}

	Ref oi = p->to;
	P = newtmp("iv", Kl, fn);
	X = newtmp("iv", Kl, fn);
	/* %I = phi(C, %X), in place of %i */
	p->to = P;
	p->cls = Kl;
	for (a=0; a<2; a++)
		if (p->blk[a] != pre)
			p->arg[a] = X;
	/* %X = add %I, 1, in place of %x */
	*xd = (Ins){.op = Oadd, .cls = Kl, .to = X, .arg = {P, getcon(1, fn)}};
	for (b=fn->start; b; b=b->link) {
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i == xd)
				continue;
			int ext = i->op == Oextuw || (sgn && i->op == Oextsw);
			for (a=0; a<2; a++) {
				Ref w = req(i->arg[a], oi) ? P : req(i->arg[a], x) ? X : R;
				if (req(w, R))
					continue;
				if (ext) {
					/* the extension of the counter is the l counter */
					*i = (Ins){.op = Ocopy, .cls = Kl, .to = i->to, .arg = {w, R}};
					break;
				}
				i->arg[a] = w;
			}
		}
		if (req(b->jmp.arg, oi))
			b->jmp.arg = P;
		else if (req(b->jmp.arg, x))
			b->jmp.arg = X;
	}
	/* Widen the latch compare too so loopvec / linrec see Kl bounds. */
	if (cd->op == Ocsltw || cd->op == Ocultw) {
		Ref nbnd;
		if (rtype(cd->arg[1]) == RCon) {
			int64_t bv = fn->con[cd->arg[1].val].bits.i;
			nbnd = getcon(sgn ? (int64_t)(int32_t)bv
				: (uint64_t)(uint32_t)bv, fn);
		} else {
			nbnd = newtmp("ivn", Kl, fn);
			vgrow(&pre->ins, (pre->nins + 1) * sizeof pre->ins[0]);
			pre->ins[pre->nins++] = (Ins){
				.op = sgn ? Oextsw : Oextuw,
				.cls = Kl,
				.to = nbnd,
				.arg = {cd->arg[1], R},
			};
		}
		*cd = (Ins){
			.op = sgn ? Ocsltl : Ocultl,
			.cls = Kw,
			.to = cd->to,
			.arg = {X, nbnd},
		};
	}
	return 1;
}

/* A loop header whose one predecessor outside the loop also goes
 * elsewhere (a rotated loop's guard) gets a preheader on that edge, as
 * LLVM's loop-simplify makes (LLVM: LoopSimplify's
 * InsertPreheaderForLoop); 1 if any was made. */
static int
preheaders(Fn *fn)
{
	Blk *h, *p, *nb, **ps, *out;
	Phi *ph;
	uint n, k, a, nout, nblk0;
	int made = 0;

	/* fn->rpo stays as it was: new blocks join it at the next fillcfg */
	nblk0 = fn->nblk;
	for (n=0; n<nblk0; n++) {
		h = fn->rpo[n];
		out = NULL;
		nout = 0;
		int loop = 0;
		for (k=0; k<h->npred; k++) {
			p = h->pred[k];
			if (dom(h, p))
				loop = 1;
			else if (p != out) {
				out = p;
				nout++;
			}
		}
		if (!loop || nout != 1)
			continue;
		if (!out->s2 && !out->nsw && out->s1 == h && out->jmp.type == Jjmp)
			continue;
		nb = newblk();
		nb->name = strf(PFn, "%s_pre", h->name);
		nb->jmp.type = Jjmp;
		nb->s1 = h;
		nb->link = out->link;
		out->link = nb;
		fn->nblk++;
		for (k=0; k<NSUCC(out); k++) {
			ps = SUCCP(out, k);
			if (*ps == h)
				*ps = nb;
		}
		for (ph=h->phi; ph; ph=ph->link)
			for (a=0; a<ph->narg; a++)
				if (ph->blk[a] == out)
					ph->blk[a] = nb;
		made = 1;
	}
	return made;
}

void
licm(Fn *fn)
{
	Blk *h, *b, **stack;
	uchar *in, *inv;
	uint n, sp, k;
	int any;

	if (preheaders(fn)) {
		fillcfg(fn);
		filldom(fn);
	}
	filluse(fn);
	fillalias(fn);
	in = emalloc(fn->nblk);
	inv = emalloc(fn->ntmp);
	stack = emalloc(fn->nblk * sizeof stack[0]);
	any = 0;
	/* inner loops come later in RPO than their header's outer loop:
	 * walk headers backwards so code leaves the innermost loop first,
	 * then the next one out */
	for (n=fn->nblk; n-- > 0;) {
		h = fn->rpo[n];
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
			continue;
		in[h->id] = 1;
		while (sp) {
			b = stack[--sp];
			if (b == h)
				continue;   /* the body ends at its header */
			for (k=0; k<b->npred; k++)
				if (!in[b->pred[k]->id]) {
					in[b->pred[k]->id] = 1;
					stack[sp++] = b->pred[k];
				}
		}
		/* widen() makes tmps: the invariant map follows */
		free(inv);
		inv = emalloc(fn->ntmp);
		if (doloop(fn, h, in, inv)) {
			any = 1;
			filluse(fn);
		}
		if (!licm_calls && !skip("ivwiden") && widen(fn, h, in)) {
			any = 1;
			filluse(fn);
		}
	}
	free(in);
	free(inv);
	free(stack);
	if (any) {
		for (b=fn->start; b; b=b->link) {
			Ins *i, *j;
			for (i=j=b->ins; i<&b->ins[b->nins]; i++)
				if (i->op != Onop)
					*j++ = *i;
			b->nins = j - b->ins;
		}
		filluse(fn);
	}
	if (debug['G']) {
		fprintf(stderr, "\n> After LICM:\n");
		printfn(fn, stderr);
	}
}
