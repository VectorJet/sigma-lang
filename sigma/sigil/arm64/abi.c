#include "all.h"
#include "../sigil.h"

typedef struct Abi Abi;
typedef struct Class Class;

enum {
	Cstk = 1, /* pass on the stack */
	Cptr = 2, /* replaced by a pointer */
};

struct Class {
	char class;
	char ishfa;
	struct {
		char base;
		uchar size;
	} hfa;
	uint size;
	uint align;
	Typ *t;
	uchar nreg;
	uchar ngp;
	uchar nfp;
	uchar skip; /* the register left out before an even pair (+1), or 0 */
	int reg[4];
	int cls[4];
};

/* the class of an HFA of binary128 (Fq) fields: Kd temps holding a whole
 * v register (isqtmp), moved with qld/qst, 16 bytes apart */
enum { KQ = 4 };

static int
rcls(int k)
{
	return k == KQ ? Kd : k;
}

static int gpreg[12] = {R0, R1, R2, R3, R4, R5, R6, R7};
static int fpreg[12] = {V0, V1, V2, V3, V4, V5, V6, V7};
static int store[] = {
	[Kw] = Ostorew, [Kl] = Ostorel,
	[Ks] = Ostores, [Kd] = Ostored
};

/* layout of call's second argument (RCall)
 *
 *         13
 *  29   14 |    9    5   2  0
 *  |0.00|x|x|xxxx|xxxx|xxx|xx|                  range
 *        | |    |    |   |  ` gp regs returned (0..2)
 *        | |    |    |   ` fp regs returned    (0..4)
 *        | |    |    ` gp regs passed          (0..8)
 *        | |     ` fp regs passed              (0..8)
 *        | ` indirect result register x8 used  (0..1)
 *        ` env pointer passed in x9            (0..1)
 */

static int
isfloatv(Typ *t, char *cls)
{
	Field *f;
	uint n;

	for (n=0; n<t->nunion; n++)
		for (f=t->fields[n]; f->type != FEnd; f++)
			switch (f->type) {
			case Fq:
				if (*cls != (char)Kx && *cls != KQ)
					return 0;
				*cls = KQ;
				break;
			case Fs:
				if (*cls == Kd || *cls == KQ)
					return 0;
				*cls = Ks;
				break;
			case Fd:
				if (*cls == Ks || *cls == KQ)
					return 0;
				*cls = Kd;
				break;
			case FTyp:
				if (isfloatv(&typ[f->len], cls))
					break;
				/* fall through */
			default:
				return 0;
			}
	return 1;
}

static void
typclass(Class *c, Typ *t, int *gp, int *fp)
{
	uint64_t sz, hfasz;
	uint n;

	sz = (t->size + 7) & -8;
	c->t = t;
	c->class = 0;
	c->ngp = 0;
	c->nfp = 0;
	c->skip = 0;
	c->align = 8;

	if (t->align > 3)
		err("alignments larger than 8 are not supported");

	c->size = sz;
	c->hfa.base = Kx;
	c->ishfa = isfloatv(t, &c->hfa.base);
	hfasz = t->size/(c->hfa.base == KQ ? 16 : KWIDE(c->hfa.base) ? 8 : 4);
	c->ishfa &= !t->isdark && hfasz <= 4;
	c->hfa.size = hfasz;

	if (t->calign && (c->ishfa || sz <= 16))
		c->align = 16; /* on the stack */

	if (c->ishfa) {
		for (n=0; n<hfasz; n++, c->nfp++) {
			c->reg[n] = *fp++;
			c->cls[n] = c->hfa.base;
		}
		c->nreg = n;
	}
	else if (t->isdark || sz > 16 || sz == 0) {
		/* large structs are replaced by a
		 * pointer to some caller-allocated
		 * memory */
		c->class |= Cptr;
		c->size = 8;
		c->ngp = 1;
		*c->reg = *gp;
		*c->cls = Kl;
	}
	else {
		for (n=0; n<sz/8; n++, c->ngp++) {
			c->reg[n] = *gp++;
			c->cls[n] = Kl;
		}
		c->nreg = n;
	}
}

static void
sttmps(Ref tmp[], int cls[], uint nreg, Ref mem, Fn *fn)
{
	uint n;
	uint64_t off;
	Ref r;

	assert(nreg <= 4);
	off = 0;
	for (n=0; n<nreg; n++) {
		tmp[n] = newtmp("abi", rcls(cls[n]), fn);
		r = newtmp("abi", Kl, fn);
		if (cls[n] == KQ) {
			fn->tmp[tmp[n].val].sigil_ty = stype_f128;
			emit(Oqst, 0, R, tmp[n], r);
		} else
			emit(store[cls[n]], 0, R, tmp[n], r);
		emit(Oadd, Kl, r, mem, getcon(off, fn));
		off += cls[n] == KQ ? 16 : KWIDE(cls[n]) ? 8 : 4;
	}
}

/* todo, may read out of bounds */
static void
ldregs(int reg[], int cls[], int n, Ref mem, Fn *fn)
{
	int i;
	uint64_t off;
	Ref r;

	off = 0;
	for (i=0; i<n; i++) {
		r = newtmp("abi", Kl, fn);
		if (cls[i] == KQ)
			emit(Oqld, Kd, TMP(reg[i]), r, R);
		else
			emit(Oload, cls[i], TMP(reg[i]), r, R);
		emit(Oadd, Kl, r, mem, getcon(off, fn));
		off += cls[i] == KQ ? 16 : KWIDE(cls[i]) ? 8 : 4;
	}
}

/* Returned aggregates the callee builds in the caller's buffer (x8).
 * A caller always passes a fresh stack blob of its own there (selcall's
 * stkblob), so nothing else can see that buffer before the return:
 *  - nrvo: every retc returns one stack slot, whose address is only
 *    loaded from, stored to, copied or offset: the slot is the buffer;
 *  - rvocall: a block returns what its last call returned (`return
 *    f(...)`): that call writes the buffer itself. */
enum { MaxNrvo = 16 };

static Ref nrvo[MaxNrvo];
static Blk *nrvob[MaxNrvo]; /* 0: every retc returns nrvo[0] */
static uint nnrvo;
static Ins *rvocall;

static Ref
copysrc(Fn *fn, Ref r)
{
	Ins *d;
	int n;

	for (n=0; n<8 && rtype(r) == RTmp && r.val >= Tmp0; n++) {
		if (fn->tmp[r.val].ndef != 1 || !(d = fn->tmp[r.val].def)
		|| d->op != Ocopy || rtype(d->arg[0]) != RTmp)
			break;
		r = d->arg[0];
	}
	return r;
}

/* the uses of slot address r are plain accesses (or the retc) */
static int
nrvouses(Fn *fn, Ref r, int depth)
{
	Tmp *t;
	Use *u;
	Ins *i;

	if (depth > 8)
		return 0;
	t = &fn->tmp[r.val];
	for (u=t->use; u<&t->use[t->nuse]; u++) {
		if (u->type == UJmp)
			continue; /* a retc (findnrvo checks them all) */
		if (u->type != UIns)
			return 0;
		i = u->u.ins;
		if (isload(i->op) && req(i->arg[0], r))
			continue;
		if (isstore(i->op) && req(i->arg[1], r) && !req(i->arg[0], r))
			continue;
		if (i->op == Oblit0)
			continue; /* copied from or into, as bytes */
		if ((i->op == Ocopy || (i->op == Oadd
		&& (rtype(i->arg[0]) == RCon || rtype(i->arg[1]) == RCon)))
		&& rtype(i->to) == RTmp && nrvouses(fn, i->to, depth+1))
			continue;
		return 0;
	}
	return 1;
}

static void findnrvo1(Fn *, int64_t);

/* does block id return slot s? */
static int
retsit(Fn *fn, uint id, Ref s)
{
	Blk *b;

	if (id >= fn->nblk || !fn->rpo || (b = fn->rpo[id])->id != id)
		return 0;
	return b->jmp.type == Jretc && req(copysrc(fn, b->jmp.arg), s);
}

/* r, an address of slot s, is only stored to, each time in a block that
 * then returns s (sroa.c fills a slot so before each retc) */
static int
fillonly(Fn *fn, Ref r, Ref s, int depth)
{
	Tmp *t;
	Use *u;
	Ins *i;

	if (depth > 8)
		return 0;
	t = &fn->tmp[r.val];
	for (u=t->use; u<&t->use[t->nuse]; u++) {
		if (u->type == UJmp && retsit(fn, u->bid, s))
			continue;
		if (u->type != UIns) {
			return 0;
		}
		i = u->u.ins;
		if (isstore(i->op) && req(i->arg[1], r) && !req(i->arg[0], r)
		&& retsit(fn, u->bid, s))
			continue;
		if ((i->op == Ocopy || (i->op == Oadd
		&& (rtype(i->arg[0]) == RCon || rtype(i->arg[1]) == RCon)))
		&& rtype(i->to) == RTmp && fillonly(fn, i->to, s, depth+1))
			continue;
		return 0;
	}
	return 1;
}

/* the slot b returns, or R */
static Ref
retslot(Fn *fn, Blk *b, int64_t size)
{
	Ref r;
	Ins *d;

	r = copysrc(fn, b->jmp.arg);
	if (rtype(r) != RTmp || r.val < Tmp0 || fn->tmp[r.val].ndef != 1)
		return R;
	d = fn->tmp[r.val].def;
	if (!d || !isalloc(d->op) || rtype(d->arg[0]) != RCon
	|| fn->con[d->arg[0].val].bits.i < size)
		return R;
	return r;
}

static void
findnrvo(Fn *fn)
{
	Blk *b;
	Ref r;
	Class cr;
	int64_t size;
	uint n;

	nnrvo = 0;
	if (fn->retty < 0 || skip("nrvo"))
		return;
	typclass(&cr, &typ[fn->retty], gpreg, fpreg);
	if (!(cr.class & Cptr))
		return;
	filluse(fn);
	size = typ[fn->retty].size;
	/* each block that fills a slot of its own and returns it */
	for (b=fn->start; b; b=b->link) {
		if (b->jmp.type != Jretc)
			continue;
		r = retslot(fn, b, size);
		if (req(r, R) || nnrvo == MaxNrvo)
			continue;
		for (n=0; n<nnrvo; n++)
			if (req(nrvo[n], r))
				break;
		if (n < nnrvo) {
			/* one more block returning it */
			if (nrvob[n] && nrvob[n] != b && nnrvo < MaxNrvo) {
				nrvo[nnrvo] = r;
				nrvob[nnrvo++] = b;
			}
			continue;
		}
		if (!fillonly(fn, r, r, 0))
			continue;
		nrvo[nnrvo] = r;
		nrvob[nnrvo++] = b;
	}
	if (nnrvo)
		return;
	findnrvo1(fn, size);
}

/* one slot every retc returns */
static void
findnrvo1(Fn *fn, int64_t size)
{
	Blk *b;
	Ref r, s;
	Class cr;

	(void)cr;
	typclass(&cr, &typ[fn->retty], gpreg, fpreg);
	if (!(cr.class & Cptr))
		return;
	filluse(fn);
	s = R;
	for (b=fn->start; b; b=b->link) {
		if (b->jmp.type != Jretc)
			continue;
		r = retslot(fn, b, size);
		if (req(r, R) || (!req(s, R) && !req(s, r)))
			return;
		s = r;
	}
	if (req(s, R) || !nrvouses(fn, s, 0))
		return;
	nrvo[0] = s;
	nrvob[0] = 0;
	nnrvo = 1;
}

/* b returns what is already in the buffer */
static int
inbuf(Blk *b)
{
	uint n;

	if (rvocall)
		return 1;
	for (n=0; n<nnrvo; n++)
		if (!nrvob[n] || nrvob[n] == b)
			return 1;
	return 0;
}

/* the call in b whose result b returns, if it may write x8's buffer
 * (copies followed within b: the start block's definitions moved) */
static Ins *
findrvocall(Fn *fn, Blk *b)
{
	Ref r;
	Ins *i;
	Class cr;

	if (b->jmp.type != Jretc || rtype(fn->retr) != RTmp || skip("rvocall"))
		return 0;
	r = b->jmp.arg;
	for (i=&b->ins[b->nins]; i!=b->ins;) {
		i--;
		if (i->op == Ocopy && req(i->to, r) && rtype(i->arg[0]) == RTmp) {
			r = i->arg[0];
			continue;
		}
		if (i->op != Ocall)
			continue;
		if (!req(i->to, r) || req(i->arg[1], R)
		|| typ[i->arg[1].val].size != typ[fn->retty].size)
			return 0;
		typclass(&cr, &typ[i->arg[1].val], gpreg, fpreg);
		return cr.class & Cptr ? i : 0;
	}
	return 0;
}

static void
selret(Blk *b, Fn *fn)
{
	int j, k, cty;
	Ref r;
	Class cr;

	j = b->jmp.type;

	if (!isret(j) || j == Jret0)
		return;

	r = b->jmp.arg;
	b->jmp.type = Jret0;

	if (j == Jretc) {
		typclass(&cr, &typ[fn->retty], gpreg, fpreg);
		if (cr.class & Cptr) {
			assert(rtype(fn->retr) == RTmp);
			/* already in the buffer (nrvo: every retc returns
			 * the slot; rvocall) */
			if (!inbuf(b)) {
				emit(Oblit1, 0, R, INT(cr.t->size), R);
				emit(Oblit0, 0, R, r, fn->retr);
			}
			cty = 0;
		} else {
			ldregs(cr.reg, cr.cls, cr.nreg, r, fn);
			cty = (cr.nfp << 2) | cr.ngp;
		}
	} else {
		k = j - Jretw;
		if (KBASE(k) == 0) {
			emit(Ocopy, k, TMP(R0), r, R);
			cty = 1;
		} else {
			emit(Ocopy, k, TMP(V0), r, R);
			cty = 1 << 2;
		}
	}

	b->jmp.arg = CALL(cty);
}

static int
argsclass(Ins *i0, Ins *i1, Class *carg)
{
	int va, envc, ngp, nfp, *gp, *fp;
	Class *c;
	Ins *i;

	va = 0;
	envc = 0;
	gp = gpreg;
	fp = fpreg;
	ngp = 8;
	nfp = 8;
	for (i=i0, c=carg; i<i1; i++, c++)
		switch (i->op) {
		case Oargsb:
		case Oargub:
		case Oparsb:
		case Oparub:
			c->size = 1;
			goto Scalar;
		case Oargsh:
		case Oarguh:
		case Oparsh:
		case Oparuh:
			c->size = 2;
			goto Scalar;
		case Opar:
		case Oarg:
			c->size = 8;
			if (T.apple && !KWIDE(i->cls))
				c->size = 4;
		Scalar:
			c->align = c->size;
			*c->cls = i->cls;
			if (va) {
				c->class |= Cstk;
				c->size = 8;
				c->align = 8;
				break;
			}
			if (KBASE(i->cls) == 0 && ngp > 0) {
				ngp--;
				*c->reg = *gp++;
				break;
			}
			if (KBASE(i->cls) == 1 && nfp > 0) {
				nfp--;
				*c->reg = *fp++;
				break;
			}
			c->class |= Cstk;
			break;
		case Oparc:
		case Oargc:
			typclass(c, &typ[i->arg[0].val], gp, fp);
			/* 16-aligned: an even register first (AAPCS64 C.10;
			 * Apple's ABI leaves it out). The register skipped is
			 * still one the call reads (selcall zeroes it) */
			if (c->ngp == 2 && c->t->calign && !T.apple
			&& ((gp - gpreg) & 1) && ngp > 2) {
				typclass(c, &typ[i->arg[0].val], gp+1, fp);
				c->skip = *gp + 1;
				gp++;
				ngp--;
			}
			if (c->ngp <= ngp) {
				if (c->nfp <= nfp) {
					ngp -= c->ngp;
					nfp -= c->nfp;
					gp += c->ngp;
					fp += c->nfp;
					break;
				} else
					nfp = 0;
			} else
				ngp = 0;
			c->class |= Cstk;
			break;
		case Opare:
		case Oarge:
			*c->reg = R9;
			*c->cls = Kl;
			envc = 1;
			break;
		case Oargv:
			va = T.apple != 0;
			break;
		default:
			die("unreachable");
		}

	return envc << 14 | (gp-gpreg) << 5 | (fp-fpreg) << 9;
}

bits
arm64_retregs(Ref r, int p[2])
{
	bits b;
	int ngp, nfp;

	assert(rtype(r) == RCall);
	ngp = r.val & 3;
	nfp = (r.val >> 2) & 7;
	if (p) {
		p[0] = ngp;
		p[1] = nfp;
	}
	b = 0;
	while (ngp--)
		b |= BIT(R0+ngp);
	while (nfp--)
		b |= BIT(V0+nfp);
	return b;
}

bits
arm64_argregs(Ref r, int p[2])
{
	bits b;
	int ngp, nfp, x8, x9;

	assert(rtype(r) == RCall);
	ngp = (r.val >> 5) & 15;
	nfp = (r.val >> 9) & 15;
	x8 = (r.val >> 13) & 1;
	x9 = (r.val >> 14) & 1;
	if (p) {
		p[0] = ngp + x8 + x9;
		p[1] = nfp;
	}
	b = 0;
	while (ngp--)
		b |= BIT(R0+ngp);
	while (nfp--)
		b |= BIT(V0+nfp);
	return b | ((bits)x8 << R8) | ((bits)x9 << R9);
}

static void
stkblob(Ref r, Class *c, Fn *fn, Insl **ilp)
{
	Insl *il;
	int al;
	uint64_t sz;

	il = alloc(sizeof *il);
	al = c->t->align - 2; /* NAlign == 3 */
	if (al < 0)
		al = 0;
	sz = c->class & Cptr ? c->t->size : c->size;
	il->i = (Ins){Oalloc+al, Kl, r, {getcon(sz, fn)}, NULL, {NULL, NULL}};
	il->link = *ilp;
	*ilp = il;
}

/* by-value aggregate arguments passed in their own slot, without the
 * caller's copy (argslot.c decides which) */
enum { MaxArgSlot = 32 };
static Ref argslotv[MaxArgSlot];
static uint nargslot;

static int
isargslot(Ref r)
{
	uint n;

	for (n=0; n<nargslot; n++)
		if (req(argslotv[n], r))
			return 1;
	return 0;
}

static void
findargslots(Fn *fn)
{
	Blk *b;
	Ins *i;
	Class cl;

	nargslot = 0;
	if (skip("argslot"))
		return;
	/* def and ndef, current (findnrvo fills them only for its own case) */
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Oargc)
				goto any;
	return;
any:
	filluse(fn);
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op != Oargc || rtype(i->arg[1]) != RTmp
			|| i->arg[1].val < Tmp0 || nargslot == MaxArgSlot)
				continue;
			typclass(&cl, &typ[i->arg[0].val], gpreg, fpreg);
			if (!(cl.class & Cptr))
				continue;
			if (isargslot(i->arg[1]))
				continue;
			if (argslot_ok(fn, i->arg[1], typ[i->arg[0].val].size))
				argslotv[nargslot++] = i->arg[1];
		}
}

static uint
align(uint x, uint al)
{
	return (x + al-1) & -al;
}

static void
selcall(Fn *fn, Ins *i0, Ins *i1, Insl **ilp)
{
	Ins *i;
	Class *ca, *c, cr;
	int op, cty;
	uint n, stk, off;;
	Ref r, rstk, tmp[4];

	ca = alloc((i1-i0) * sizeof ca[0]);
	cty = argsclass(i0, i1, ca);

	stk = 0;
	for (i=i0, c=ca; i<i1; i++, c++) {
		if (c->class & Cptr) {
			if (isargslot(i->arg[1])) {
				/* passed in place: no blob, no blit */
				i->arg[0] = i->arg[1];
				i->arg[1] = R;
			} else {
				i->arg[0] = newtmp("abi", Kl, fn);
				stkblob(i->arg[0], c, fn, ilp);
			}
			i->op = Oarg;
		}
		if (c->class & Cstk) {
			stk = align(stk, c->align);
			stk += c->size;
		}
	}
	stk = align(stk, 16);
	rstk = getcon(stk, fn);
	if (stk)
		emit(Oadd, Kl, TMP(SP), TMP(SP), rstk);

	if (!req(i1->arg[1], R)) {
		typclass(&cr, &typ[i1->arg[1].val], gpreg, fpreg);
		if (i1 != rvocall)
			stkblob(i1->to, &cr, fn, ilp);
		cty |= (cr.nfp << 2) | cr.ngp;
		if (cr.class & Cptr) {
			/* spill & rega expect calls to be
			 * followed by copies from regs,
			 * so we emit a dummy
			 */
			cty |= 1 << 13 | 1;
			emit(Ocopy, Kw, R, TMP(R0), R);
		} else {
			sttmps(tmp, cr.cls, cr.nreg, i1->to, fn);
			for (n=0; n<cr.nreg; n++) {
				r = TMP(cr.reg[n]);
				emit(Ocopy, rcls(cr.cls[n]), tmp[n], r, R);
			}
		}
	} else {
		if (KBASE(i1->cls) == 0) {
			emit(Ocopy, i1->cls, i1->to, TMP(R0), R);
			cty |= 1;
		} else {
			emit(Ocopy, i1->cls, i1->to, TMP(V0), R);
			cty |= 1 << 2;
		}
	}

	emit(Ocall, 0, R, i1->arg[0], CALL(cty));

	if (cty & (1 << 13)) {
		/* struct return argument */
		emit(Ocopy, Kl, TMP(R8), i1->to, R);
		if (i1 == rvocall)
			emit(Ocopy, Kl, i1->to, fn->retr, R);
	}

	for (i=i0, c=ca; i<i1; i++, c++) {
		if ((c->class & Cstk) != 0)
			continue;
		if (i->op == Oarg || i->op == Oarge || isargbh(i->op))
			emit(Ocopy, *c->cls, TMP(*c->reg), i->arg[0], R);
		if (i->op == Oargc) {
			ldregs(c->reg, c->cls, c->nreg, i->arg[1], fn);
			if (c->skip)
				emit(Ocopy, Kl, TMP(c->skip - 1), getcon(0, fn), R);
		}
	}

	/* populate the stack */
	off = 0;
	for (i=i0, c=ca; i<i1; i++, c++) {
		if ((c->class & Cstk) == 0)
			continue;
		off = align(off, c->align);
		r = newtmp("abi", Kl, fn);
		if (i->op == Oarg || isargbh(i->op)) {
			switch (c->size) {
			case 1: op = Ostoreb; break;
			case 2: op = Ostoreh; break;
			case 4:
			case 8: op = store[*c->cls]; break;
			default: die("unreachable");
			}
			emit(op, 0, R, i->arg[0], r);
		} else {
			assert(i->op == Oargc);
			emit(Oblit1, 0, R, INT(c->size), R);
			emit(Oblit0, 0, R, i->arg[1], r);
		}
		emit(Oadd, Kl, r, TMP(SP), getcon(off, fn));
		off += c->size;
	}
	if (stk)
		emit(Osub, Kl, TMP(SP), TMP(SP), rstk);

	for (i=i0, c=ca; i<i1; i++, c++)
		if ((c->class & Cptr) && !req(i->arg[1], R)) {
			emit(Oblit1, 0, R, INT(c->t->size), R);
			emit(Oblit0, 0, R, i->arg[1], i->arg[0]);
		}
}

static Params
selpar(Fn *fn, Ins *i0, Ins *i1)
{
	Class *ca, *c, cr;
	Insl *il;
	Ins *i;
	int op, n, cty;
	uint off;
	Ref r, tmp[16], *t;

	ca = alloc((i1-i0) * sizeof ca[0]);
	curi = &insb[NIns];

	cty = argsclass(i0, i1, ca);
	fn->reg = arm64_argregs(CALL(cty), 0);
	for (i=i0, c=ca; i<i1; i++, c++)
		if (i->op == Oparc && c->skip)
			fn->reg &= ~BIT(c->skip - 1); /* nobody reads it */

	il = 0;
	t = tmp;
	for (i=i0, c=ca; i<i1; i++, c++) {
		if (i->op != Oparc || (c->class & (Cptr|Cstk)))
			continue;
		sttmps(t, c->cls, c->nreg, i->to, fn);
		stkblob(i->to, c, fn, &il);
		t += c->nreg;
	}
	for (; il; il=il->link)
		emiti(il->i);

	if (fn->retty >= 0) {
		typclass(&cr, &typ[fn->retty], gpreg, fpreg);
		if (cr.class & Cptr) {
			fn->retr = newtmp("abi", Kl, fn);
			emit(Ocopy, Kl, fn->retr, TMP(R8), R);
			fn->reg |= BIT(R8);
		}
	}

	t = tmp;
	off = 0;
	for (i=i0, c=ca; i<i1; i++, c++)
		if (i->op == Oparc && !(c->class & Cptr)) {
			if (c->class & Cstk) {
				off = align(off, c->align);
				fn->tmp[i->to.val].slot = -(off+2);
				off += c->size;
			} else
				for (n=0; n<c->nreg; n++) {
					r = TMP(c->reg[n]);
					emit(Ocopy, rcls(c->cls[n]), *t++, r, R);
				}
		} else if (c->class & Cstk) {
			off = align(off, c->align);
			if (isparbh(i->op))
				op = Oloadsb + (i->op - Oparsb);
			else
				op = Oload;
			emit(op, *c->cls, i->to, SLOT(-(off+2)), R);
			off += c->size;
		} else {
			emit(Ocopy, *c->cls, i->to, TMP(*c->reg), R);
		}

	return (Params){
		.stk = align(off, 8),
		.ngp = (cty >> 5) & 15,
		.nfp = (cty >> 9) & 15
	};
}

Blk *
split(Fn *fn, Blk *b)
{
	Blk *bn;

	++fn->nblk;
	bn = newblk();
	idup(bn, curi, &insb[NIns]-curi);
	curi = &insb[NIns];
	bn->visit = ++b->visit;
	bn->name = strf(PFn, "%s.%d", b->name, b->visit);
	bn->loop = b->loop;
	bn->link = b->link;
	b->link = bn;
	return bn;
}

void
chpred(Blk *b, Blk *bp, Blk *bp1)
{
	Phi *p;
	uint a;

	for (p=b->phi; p; p=p->link) {
		for (a=0; p->blk[a]!=bp; a++)
			assert(a+1<p->narg);
		p->blk[a] = bp1;
	}
}

static Params par; /* selpar's result, for vastart */

static void
parhook(Fn *fn, Ins *i0, Ins *i1)
{
	par = selpar(fn, i0, i1);
}

/* the returned slots are the caller's buffer */
static void
parsdone(Fn *fn)
{
	Blk *b;
	Ins *i;
	uint n;

	if (!nnrvo)
		return;
	b = fn->start;
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		if (!isalloc(i->op))
			continue;
		for (n=0; n<nnrvo; n++)
			if (req(i->to, nrvo[n]))
				*i = (Ins){.op = Ocopy, .cls = Kl,
					.to = nrvo[n], .arg = {fn->retr, R}};
	}
}

static void
blkstart(Fn *fn, Blk *b)
{
	rvocall = findrvocall(fn, b);
}

/* syscall: number in x8, args in x0..x5 */
static void
selsys(Fn *fn, Ins *i0, Ins *i1)
{
	static int syregs[7] = { R8, R0, R1, R2, R3, R4, R5 };

	(void)fn;
	selsysregs(i0, i1, syregs, R0, 5);
}

static int
selins(Fn *fn, Blk *b, Ins *i)
{
	switch (i->op) {
	case Ovastart:
		if (T.apple)
			apple_selvastart(fn, par, i->arg[0]);
		else
			arm64_selvastart(fn, par, i->arg[0]);
		return 1;
	case Ovaarg:
		if (T.apple)
			apple_selvaarg(fn, b, i);
		else
			arm64_selvaarg(fn, b, i);
		return 1;
	}
	return 0;
}

static AbiHooks hooks = {
	.selpar = parhook,
	.parsdone = parsdone,
	.blkstart = blkstart,
	.selret = selret,
	.selcall = selcall,
	.selsys = selsys,
	.selins = selins,
};

void
arm64_abi(Fn *fn)
{
	findnrvo(fn);
	findargslots(fn);
	rvocall = 0;
	fn->vanofp = fn->vararg && !T.apple && vanofp(fn);
	abilower(fn, &hooks);
}

/* abi0 for apple target; introduces
 * necessary sign extensions in calls
 * and returns
 */
void
apple_extsb(Fn *fn)
{
	Blk *b;
	Ins *i0, *i1, *i;
	int j, op;
	Ref r;

	for (b=fn->start; b; b=b->link) {
		curi = &insb[NIns];
		j = b->jmp.type;
		if (isretbh(j)) {
			r = newtmp("abi", Kw, fn);
			op = Oextsb + (j - Jretsb);
			emit(op, Kw, r, b->jmp.arg, R);
			b->jmp.arg = r;
			b->jmp.type = Jretw;
		}
		for (i=&b->ins[b->nins]; i>b->ins;) {
			emiti(*--i);
			if (i->op != Ocall)
				continue;
			for (i0=i1=i; i0>b->ins; i0--)
				if (!isarg((i0-1)->op))
					break;
			for (i=i1; i>i0;) {
				emiti(*--i);
				if (isargbh(i->op)) {
					i->to = newtmp("abi", Kl, fn);
					curi->arg[0] = i->to;
				}
			}
			for (i=i1; i>i0;)
				if (isargbh((--i)->op)) {
					op = Oextsb + (i->op - Oargsb);
					emit(op, Kw, i->to, i->arg[0], R);
				}
		}
		idup(b, curi, &insb[NIns]-curi);
	}

	if (debug['A']) {
		fprintf(stderr, "\n> After Apple pre-ABI:\n");
		printfn(fn, stderr);
	}
}
