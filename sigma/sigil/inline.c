/*
 * inline.c — small functions are copied into their callers.
 *
 * sigil compiles a file's functions one by one (parse, optimize, emit), so a
 * function can only take in the bodies of those defined before it (sigc
 * emits a program callees first: imported modules in import order, the
 * program's own module last). After ssa(), each small function with plain
 * scalar parameters, no stack slots and a scalar (or no) result is kept
 * (inl_capture). A later function's call to one of them, with plain scalar
 * arguments, is replaced by a renamed copy of that body (inl_apply): the
 * parameters become the arguments, every other temporary a fresh one,
 * constants are interned again (LLVM's always-inline of tiny leaves).
 *
 * Two shapes are kept:
 *   - a single block of at most InlMax instructions with no calls: copied
 *     in place of the call, the result copied to the call's destination;
 *   - up to InlBlk blocks (jmp / jnz / switch / ret / hlt, nothing jumping
 *     back to the entry), at most InlHot instructions (copies aside) outside
 *     the blocks that end in hlt. A block other than the entry may call (a
 *     guarded refill or slow path); its call and arguments count toward
 *     InlHot. The cold blocks (a checked operation's panic: arguments, a call
 *     to the panic routine, hlt) may call. The caller's block is split at the
 *     call: the part before jumps to the copied entry, every copied ret jumps
 *     to the part after, whose phi (or a copy, for one ret) takes the result.
 *     Nearly every Sigma accessor has such a panic branch from checked
 *     arithmetic, so this is the common shape.
 *
 * A call in a loop is worth more: a body with at most InlRefs calls in the
 * file may cost up to InlLoop there, and the caller may grow further for it
 * (budget1), but not inside a big body that this rule already brought in.
 *
 * The functions stay emitted as well: other files call them.
 */
#include "all.h"

void parse_sigil(SigilUnit *, FILE *, char *, Sink *, ParseMode); /* sigil.h */

enum {
	InlMax = 24, /* single block: body instructions, parameters and copies not counted */
	InlBlk = 24, /* blocks of a multi-block body (perlin's grad: 4 ?: diamonds, 17) */
	InlHot = 24, /* instructions outside the hlt blocks, copies not counted */
	/* a caller's growth: a body of at most InlTiny instructions always goes
	 * in (a call costs about as much); a larger one only while the caller
	 * has grown by at most half its size (at least InlGrow) and stays
	 * under InlCeil instructions */
	InlTiny = 12,
	/* the same for straight-line floating-point arithmetic (Inl.fp: a
	 * vector add or scale): a call there also spills most of the caller's
	 * live fp registers. Integer bodies too: bc (Ptrdist) ran 0.8%
	 * slower. InlTiny itself at 24: sigc +6% text, 11% more work to
	 * compile it, no faster */
	InlFp = 24,
	/* constant-argument specialisation: bodies up to InlSpec times the
	 * limits above are kept too, and go into a call only when the call's
	 * constant arguments fold them down to those limits (spec_cost) */
	InlSpec = 4,
	/* a call in a loop: the callee's constants and its reads of what the
	 * loop does not write move out of the loop, and more turns of it fit in
	 * the machine's window (a map lookup misses the cache each time), so a
	 * larger body pays (LLVM's threshold is about this many everywhere).
	 * The calls such a body brings are looked at too, InlNest deep */
	InlLoop = 60,
	InlRefs = 6, /* ... of a function with at most this many references */
	InlNest = 2,
	InlGrow = 48,
	InlCeil = 4000,
	/* -O1: another module's body (--avail) goes in only when it is no
	 * larger than the call it replaces (sigld, -O1: +17% text, no speed) */
	InlO1Avail = 4,
	/*
	 * a function of this file that is not exported and is referenced just
	 * once: its one call takes the whole body (the copy replaces the
	 * function, so no code is added), calls included, up to OnceBlk blocks
	 * and OnceHot instructions, while the caller stays under InlCeil. Small
	 * static helpers in C (sigcc) were calls before: sigil built by sigcc
	 * ran 68% more instructions than built by gcc, which inlines them
	 */
	/* an aggregate parameter or result is copied a word at a time, so
	 * sroa() can split the copy and drop what is not used */
	AggMax = 64,
	OnceBlk = 256,
	OnceHot = 1000,
	/* a body that only computes, kept to be run over constants (consteval.c) */
	EvalHot = 400,
	EvalBlk = 128,
};

typedef struct IPhi IPhi;
struct IPhi {
	Ref to;
	short cls;
	struct SigilType *sigil_ty;
	uint narg;
	Ref *arg;
	int *blk;          /* predecessor block indices */
	IPhi *link;
};

typedef struct IBlk IBlk;
struct IBlk {
	IPhi *phi;
	Ins *ins;
	uint nins;
	short jmp;
	Ref jarg;
	int s1, s2;        /* successor indices, -1 for none */
	int *sw;           /* Jswitch: table target indices (s1 the default) */
	uint nsw;
	int cold;          /* hlt or an error return: not counted */
};

typedef struct Inl Inl;
struct Inl {
	char *name;
	Ins *ins;          /* single block: the parameters first, then the body */
	uint npar, nins;
	IBlk *blk;         /* multi-block: blk[0] is the entry (parameters first) */
	uint nblk;
	Tmp *tmp;          /* the callee's temporaries (class, source type) */
	int ntmp;
	Con *con;
	int ncon;
	short jmp;         /* Jretw .. Jretd, or Jret0 */
	Ref ret;
	uint cost;         /* instructions it adds (copies, cold blocks aside) */
	int loops;         /* has a loop: never tiny, loopvec() may copy it wide */
	int evalonly;      /* over all limits: kept for consteval() alone */
	int big;           /* over the limits: only for constant arguments */
	int fp;            /* one block with fp arithmetic and no calls */
	int once;          /* a private function with one reference: no limits
	                    * but OnceBlk/OnceHot, calls allowed, no budget */
	int blit;          /* retc of memory not its own: the copy copies it */
	int reads;         /* outside the hlt blocks it changes no memory: its
	                    * aggregate parameters are read in place */
	int avail;         /* another module's (--avail) */
	int pure;          /* outside the hlt blocks no store, volatile or blit:
	                    * running it again is harmless (outlined cold path) */
	int ymm;           /* it holds 32-byte vectors, so its caller will */
	Fn *tvfn;          /* the body as a function, for SIGIL_VALIDATE */
	Inl *next;
};

static Ins *slots;   /* copied stack slots, for the caller's entry block */
static int inl_outlined; /* the last inl_multi kept a call of the callee */
static uint nslot;
static Inl *inls;
static Inl **byid;   /* the kept functions by interned name */
static uint32_t nbyid;
static uint ninlblk; /* names for the copied blocks */
int inl_noinline; /* the function being compiled was declared noinline */

/* the file's functions that are not exported, by name: how many references
 * the text makes to each (calls, addresses in code or data) less those an
 * inlined copy replaced; a kept one is emitted only at the end of the file
 * (inl_flush), and only if some reference is left: a helper every call of
 * which was inlined is gone from the object */
typedef struct Priv Priv;
struct Priv { char *name; char *s, *e; int refs, deferred; uint len, next; };
static uint rhash(char *, uint);
static Priv *priv;
static uint npriv;
static uint *privhead; /* their hash table (Priv.next chains), nprivhead long */
static uint nprivhead;
static void priv_count(uint);

static Priv *
priv_find(char *nm, uint l)
{
	uint k;

	if (!npriv)
		return 0;
	for (k = privhead[rhash(nm, l) & (nprivhead - 1)]; k != -1u; k = priv[k].next)
		if (priv[k].len == l && memcmp(priv[k].name, nm, l) == 0)
			return &priv[k];
	return 0;
}

/* fn is this module's own function that the inliner may change: not from
 * --avail (its bodies stay where they are), not a replay, not exported */
static int
inl_eligible(Fn *fn)
{
	return fn->pmode == PM_Normal && fn->name && !fn->lnk.export;
}

/* fn may be inlined as a function with one reference (Inl.once) */
static int
once_ok(Fn *fn)
{
	Priv *pv;

	if (!inl_eligible(fn) || optlevel < 2 || skip("inlonce"))
		return 0;
	pv = priv_find(fn->name, strlen(fn->name));
	return pv && pv->refs == 1;
}

/* --inl-out: the module's own text (inl_reorder keeps it) and the
 * functions inl_capture kept, written by inl_write */
static char *rout;  /* inl_reorder's output, read through a stream */
static size_t routn;
static FILE *routf;
static char *xbuf;   /* the module's sigIL text */
static size_t xlen;
static struct XFn { char *s, *e, *name; uint nname; } *xfn;
static uint nxfn;
static char **xkept;
static uint nxkept;
/* the --avail inputs' functions and types, by name: a body this module
 * passes on may call one (inl_write carries it along) */
typedef struct ATxt ATxt;
struct ATxt { char *name, *text; int isfn, out; };
static ATxt *atxt;
static uint natxt;

static void
atxt_add(char *nm, uint l, char *s, char *e, int isfn)
{
	ATxt *a;

	atxt = realloc(atxt, (natxt + 1) * sizeof *atxt);
	if (!atxt)
		die("out of memory");
	a = &atxt[natxt++];
	a->name = emalloc(l + 1);
	memcpy(a->name, nm, l);
	a->name[l] = 0;
	a->text = emalloc(e - s + 2);
	memcpy(a->text, s, e - s);
	a->text[e - s] = 0;
	a->isfn = isfn;
	a->out = 0;
}

/* a ret the copy can turn into a jump: a scalar, nothing, or an aggregate
 * (retc, a pointer to the callee's result slot) */
static int
plainret(int j)
{
	return j == Jretw || j == Jretl || j == Jrets || j == Jretd || j == Jret0 || j == Jretc;
}

/* may this instruction be copied into another function? */
static int
movable(Ins *i)
{
	switch (i->op) {
	case Ocall: case Ocallhi: case Osyscall: case Osysarg:
	case Oarg: case Oargsb: case Oargub: case Oargsh: case Oarguh:
	case Oargc: case Oarge: case Oargv:
	case Opar: case Oparsb: case Oparub: case Oparsh: case Oparuh:
	case Oparc: case Opare:
	case Ovastart: case Ovaarg: case Oblit0: case Oblit1:
		return 0;
	}
	if (isalloc(i->op))
		return 0;
	return 1;
}

/* a call that records where an error started or passed (runtime/sigma_rt):
 * its block is the error path of a T!E function, as cold as a panic's, and
 * the call stays a call */
static int
tracecall(Fn *fn, Ins *i)
{
	Con *c;

	if (i->op != Ocall || rtype(i->arg[0]) != RCon)
		return 0;
	c = &fn->con[i->arg[0].val];
	return c->type == CAddr && strncmp(str(c->sym.id), "__sigma_trace_", 14) == 0;
}

static int
coldblk(Fn *fn, Blk *b)
{
	Ins *i;

	if (b->jmp.type == Jhlt)
		return 1;
	if (skip("inltrace"))
		return 0;
	for (i = b->ins; i < &b->ins[b->nins]; i++)
		if (tracecall(fn, i))
			return 1;
	return 0;
}

/* in a cold (hlt) block a call with plain arguments is fine too */
static int
coldok(Ins *i)
{
	if (i->op == Ocall || i->op == Oarg)
		return 1;
	return movable(i);
}

static int
refok(Ref r)
{
	return req(r, R) || rtype(r) == RTmp || rtype(r) == RCon;
}

/* a stack slot of constant size in the entry block: copied to the caller's
 * entry (its own slot per call site, as the caller's result buffer is) */
static int
slotok(Ins *i, int entry)
{
	return entry && isalloc(i->op) && rtype(i->arg[0]) == RCon;
}

static int
insok(Ins *i, int cold, int entry)
{
	if (slotok(i, entry))
		return refok(i->to);
	if (!(cold ? coldok(i) : movable(i)))
		return 0;
	return refok(i->arg[0]) && refok(i->arg[1]) && refok(i->to);
}

/* a parameter the copy can bind: a scalar, or an aggregate by value (a
 * pointer to the callee's own copy) of at most AggMax bytes */
static int
parok(Ins *i)
{
	if (i->op == Opar)
		return 1;
	return i->op == Oparc && !skip("inlparc") && rtype(i->arg[0]) == RType
	&& typ[i->arg[0].val].size > 0 && typ[i->arg[0].val].size <= AggMax;
}

static void
keep(Fn *fn, Inl *in)
{
	uint32_t id;

	if (getenv("SIGIL_INLDBG"))
		fprintf(stderr, "inl keep %s nblk=%u\n", fn->name, in->nblk);
	in->name = emalloc(strlen(fn->name) + 1);
	strcpy(in->name, fn->name);
	in->ntmp = fn->ntmp;
	in->tmp = emalloc(fn->ntmp * sizeof(Tmp));
	memcpy(in->tmp, fn->tmp, fn->ntmp * sizeof(Tmp));
	in->ncon = fn->ncon;
	in->con = emalloc((fn->ncon + 1) * sizeof(Con));
	memcpy(in->con, fn->con, fn->ncon * sizeof(Con));
	in->avail = fn->pmode == PM_Avail;
	in->ymm = fn->ymm;
	in->next = inls;
	inls = in;
	if (fn->pmode != PM_Avail && xbuf && !in->once && !in->evalonly) {
		xkept = realloc(xkept, (nxkept + 1) * sizeof *xkept);
		if (!xkept)
			die("out of memory");
		xkept[nxkept++] = in->name;
	}
	id = intern(in->name);
	if (id >= nbyid) {
		uint32_t n = nbyid ? nbyid : 256;
		while (n <= id)
			n *= 2;
		byid = realloc(byid, n * sizeof *byid);
		memset(byid + nbyid, 0, (n - nbyid) * sizeof *byid);
		nbyid = n;
	}
	byid[id] = in;
}

/* an aggregate result (retc) is the address of the value; a call copies
 * the value out, an inlined body hands that address over. The two agree
 * only when it is the callee's own stack slot, which every inlined copy
 * gets afresh: a pointer into other memory (vector.get's element) would
 * make the caller alias it, so such a body's copy copies the value into a
 * slot of its own (retcopy) */
static int
retc_ok(Ins *ins, uint n, Ref r)
{
	Ins *i;

	if (rtype(r) != RTmp)
		return 0;
	for (i = ins; i < &ins[n]; i++)
		if (req(i->to, r))
			return isalloc(i->op);
	return 0;
}

/* a body of several blocks: kept when it has the multi-block shape */
/* fn takes scalars and returns one, and touches no memory on the way */
static int
computes(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b = fn->start; b; b = b->link) {
		if (b->jmp.type == Jhlt)
			continue;
		if (isret(b->jmp.type) && (b->jmp.type < Jretw || b->jmp.type > Jretd))
			return 0;
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (i->op != Onop && i->op != Ocopy && i->op != Opar && i->op != Oarg
			&& i->op != Ocall && !optab[i->op].canfold)
				return 0;
	}
	return 1;
}

static void
capture_multi(Fn *fn)
{
	Blk *b, *bl[OnceBlk];
	Ins *i;
	Phi *p;
	uint nb, k, np, hot, n, maxb;
	int ret, any, blit, pure, once, calls, cold, evalonly;
	uint ncold;
	Inl *in;
	IBlk *ib;
	IPhi **pp, *ip;

	once = once_ok(fn);
	maxb = once ? OnceBlk : skip("consteval") ? InlBlk * 2 : EvalBlk;
	calls = 0;
	nb = 0;
	for (b = fn->start; b; b = b->link) {
		if (nb == maxb)
			return;
		b->visit = nb;
		bl[nb++] = b;
	}
	ret = -1;
	any = 0;
	hot = 0;
	np = 0;
	ncold = 0;
	for (k = 0; k < nb; k++) {
		b = bl[k];
		cold = coldblk(fn, b);
		ncold += cold && b->jmp.type != Jhlt;
		if (b->s1 == fn->start || b->s2 == fn->start)
			return;
		for (n = 0; n < b->nsw; n++)
			if (b->sw[n] == fn->start)
				return;
		if (plainret(b->jmp.type)) {
			if (ret >= 0 && ret != b->jmp.type)
				return;
			ret = b->jmp.type;
			if (b->jmp.type != Jret0 && !refok(b->jmp.arg))
				return;
			any = 1;
		} else if (b->jmp.type == Jjnz || b->jmp.type == Jswitch) {
			if (!refok(b->jmp.arg))
				return;
		} else if (b->jmp.type != Jjmp && b->jmp.type != Jhlt)
			return;
		i = b->ins;
		if (k == 0) {
			if (b->phi)
				return;
			for (; i < &b->ins[b->nins] && parok(i); i++)
				np++;
		}
		for (; i < &b->ins[b->nins]; i++) {
			/* a call is fine outside the entry block: a guarded slow
			 * path (salsa20's `if (ptr == 0) refill();`), counted hot */
			/* a call in the entry block too, when the body is small
			 * (a constructor's malloc then init: new_Toggle) */
			if (!insok(i, b->jmp.type == Jhlt || once || k != 0
			|| !skip("inlcall"), k == 0))
				return;
			if (!cold && i->op != Onop && i->op != Ocopy)
				hot++;
			if (!cold && i->op == Ocall)
				calls = 1;
		}
		for (p = b->phi; p; p = p->link)
			for (n = 0; n < p->narg; n++)
				if (!refok(p->arg[n]))
					return;
	}
	if (!any)
		return;
	evalonly = !once && (hot > InlHot * InlSpec || nb > InlBlk * 2);
	if (evalonly ? hot > EvalHot || !computes(fn) || skip("consteval") : hot > OnceHot)
		return;
	/* within the plain limits and with no hot call it is an ordinary
	 * body (its constant-argument specialisation applies) */
	if (once && !calls && hot <= InlHot * (skip("oncemid") ? InlSpec : 1) && nb - ncold <= InlBlk)
		once = 0;
	pure = 1;
	for (k = 0; k < nb; k++)
		if (bl[k]->jmp.type != Jhlt)
			for (i = bl[k]->ins; i < &bl[k]->ins[bl[k]->nins]; i++)
				if (isstore(i->op) || isvstore(i->op) || isvload(i->op)
				|| i->op == Oblit0 || i->op == Oblit1 || i->op == Ocall)
					pure = 0;
	blit = 0;
	if (ret == Jretc)
		for (k = 0; k < nb; k++)
			if (bl[k]->jmp.type == Jretc
			&& !retc_ok(bl[0]->ins, bl[0]->nins, bl[k]->jmp.arg))
				blit = 1;
	in = emalloc(sizeof *in);
	memset(in, 0, sizeof *in);
	in->cost = hot + 2 * blit;
	in->evalonly = evalonly;
	in->big = !once && (hot > InlHot || nb - ncold > InlBlk);
	in->once = once;
	in->blit = blit;
	in->reads = pure;
	/* a once body's cold blocks are copied too: the function goes */
	in->pure = !once && pure && ret != Jretc;
	in->npar = np;
	in->nblk = nb;
	in->jmp = ret;
	in->blk = emalloc(nb * sizeof(IBlk));
	for (k = 0; k < nb; k++) {
		b = bl[k];
		ib = &in->blk[k];
		ib->nins = b->nins;
		ib->ins = emalloc((b->nins + 1) * sizeof(Ins));
		memcpy(ib->ins, b->ins, b->nins * sizeof(Ins));
		ib->jmp = b->jmp.type;
		ib->jarg = b->jmp.arg;
		ib->cold = coldblk(fn, b);
		ib->s1 = b->s1 ? (int)b->s1->visit : -1;
		if ((b->s1 && b->s1->visit <= b->visit)
		|| (b->s2 && b->s2->visit <= b->visit))
			in->loops = 1;
		ib->s2 = b->s2 ? (int)b->s2->visit : -1;
		ib->nsw = b->nsw;
		ib->sw = 0;
		if (b->nsw) {
			ib->sw = emalloc(b->nsw * sizeof(int));
			for (n = 0; n < b->nsw; n++)
				ib->sw[n] = b->sw[n]->visit;
		}
		ib->phi = 0;
		pp = &ib->phi;
		for (p = b->phi; p; p = p->link) {
			ip = emalloc(sizeof *ip);
			ip->to = p->to;
			ip->cls = p->cls;
			ip->sigil_ty = p->sigil_ty;
			ip->narg = p->narg;
			ip->arg = emalloc(p->narg * sizeof(Ref));
			ip->blk = emalloc(p->narg * sizeof(int));
			for (n = 0; n < p->narg; n++) {
				ip->arg[n] = p->arg[n];
				ip->blk[n] = p->blk[n]->visit;
			}
			ip->link = 0;
			*pp = ip;
			pp = &ip->link;
		}
	}
	keep(fn, in);
}

void
inl_capture(Fn *fn)
{
	Blk *b;
	Ins *i;
	uint np, nb;
	int blit, once, calls, fp, reads;
	Inl *in;

	if (getenv("SIGIL_INLDBG") && strcmp(getenv("SIGIL_INLDBG"), fn->name) == 0)
		printfn(fn, stderr);
	if (getenv("SIGIL_INLDBG"))
		fprintf(stderr, "inl seen %s\n", fn->name);
	if (gflag || !fn->name || inl_noinline)
		return;
	/* the limb-band helpers stay shared: each wide operation ends in a tail
	 * jump to one, which is already cheap */
	if (strncmp(fn->name, "__sigil_w_", 10) == 0)
		return;
	b = fn->start;
	if (!b)
		return;
	if (b->link) {
		capture_multi(fn);
		return;
	}
	if (b->phi || !plainret(b->jmp.type))
		return;
	if (b->jmp.type != Jret0 && !refok(b->jmp.arg))
		return;
	blit = b->jmp.type == Jretc && !retc_ok(b->ins, b->nins, b->jmp.arg);
	once = once_ok(fn);
	calls = 0;
	reads = 1;
	np = 0;
	for (i = b->ins; i < &b->ins[b->nins] && parok(i); i++)
		np++;
	nb = 0;
	fp = 0;
	for (; i < &b->ins[b->nins]; i++) {
		if (!insok(i, once || !skip("inlcall"), 1))
			return;
		if (KBASE(i->cls) == 1
		&& (i->op == Oadd || i->op == Osub || i->op == Omul || i->op == Odiv))
			fp = 1;
		if (i->op != Onop && i->op != Ocopy)
			nb++;
		if (i->op == Ocall)
			calls = 1;
		if (isstore(i->op) || isvstore(i->op) || i->op == Ocall)
			reads = 0;
	}
	if (nb > (once ? OnceHot : InlMax * InlSpec))
		return;
	/* a small body with calls goes in as it is (no specialisation) */
	if (calls && !once && nb > InlMax)
		return;
	if (once && !calls && nb <= InlMax * (skip("oncemid") ? InlSpec : 1))
		once = 0;
	in = emalloc(sizeof *in);
	memset(in, 0, sizeof *in);
	in->npar = np;
	in->cost = nb + 2 * blit;
	in->fp = fp && !calls;
	in->big = !once && nb > InlMax;
	in->once = once;
	in->blit = blit;
	in->reads = reads;
	in->nins = b->nins;
	in->ins = emalloc((b->nins + 1) * sizeof(Ins));
	memcpy(in->ins, b->ins, b->nins * sizeof(Ins));
	in->jmp = b->jmp.type;
	in->ret = b->jmp.arg;
	keep(fn, in);
}

static Inl *
inl_find(Fn *fn, Ref callee)
{
	Con *c;

	if (rtype(callee) != RCon)
		return 0;
	c = &fn->con[callee.val];
	if (c->type != CAddr || c->bits.i != 0)
		return 0;
	if (strncmp(str(c->sym.id), "__sigma_trace_", 14) == 0 && !skip("inltrace"))
		return 0;
	if (c->sym.id < nbyid)
		return byid[c->sym.id];
	return 0;
}

/* SIGIL_VALIDATE (tv.c): the kept body of the callee as a function the
 * evaluator can run, so a call it inlines and the call it replaces run
 * the same code; 0 when there is none. Made once, in the heap. */
Fn *
inl_fn(Fn *caller, Ref callee)
{
	Inl *in;
	Fn *f;
	Blk **bl, *b;
	IPhi *ip;
	Phi *p, **pp;
	uint k, n;

	in = inl_find(caller, callee);
	if (!in)
		return 0;
	if (in->tvfn)
		return in->tvfn;
	f = emalloc(sizeof *f);
	f->name = in->name;
	f->tmp = in->tmp;
	f->ntmp = in->ntmp;
	f->con = in->con;
	f->ncon = in->ncon;
	f->retty = -1;
	n = in->nblk ? in->nblk : 1;
	bl = emalloc(n * sizeof bl[0]);
	for (k = 0; k < n; k++)
		bl[k] = emalloc(sizeof(Blk));
	for (k = 0; k < n; k++) {
		b = bl[k];
		b->id = k;
		b->link = k+1 < n ? bl[k+1] : 0;
		if (!in->nblk) {
			b->ins = in->ins;
			b->nins = in->nins;
			b->jmp.type = in->jmp;
			b->jmp.arg = in->ret;
			continue;
		}
		b->ins = in->blk[k].ins;
		b->nins = in->blk[k].nins;
		b->jmp.type = in->blk[k].jmp;
		b->jmp.arg = in->blk[k].jarg;
		b->s1 = in->blk[k].s1 >= 0 ? bl[in->blk[k].s1] : 0;
		b->s2 = in->blk[k].s2 >= 0 ? bl[in->blk[k].s2] : 0;
		b->nsw = in->blk[k].nsw;
		if (b->nsw) {
			b->sw = emalloc(b->nsw * sizeof(Blk *));
			for (uint a = 0; a < b->nsw; a++)
				b->sw[a] = bl[in->blk[k].sw[a]];
		}
		pp = &b->phi;
		for (ip = in->blk[k].phi; ip; ip = ip->link) {
			p = emalloc(sizeof *p);
			p->to = ip->to;
			p->cls = ip->cls;
			p->narg = ip->narg;
			p->arg = ip->arg;
			p->blk = emalloc(ip->narg * sizeof(Blk *));
			for (uint a = 0; a < ip->narg; a++)
				p->blk[a] = bl[ip->blk[a]];
			*pp = p;
			pp = &p->link;
		}
	}
	f->start = bl[0];
	f->nblk = n;
	in->tvfn = f;
	return f;
}

static int
retcls(int j)
{
	return j == Jretw ? Kw : j == Jretl || j == Jretc ? Kl : j == Jrets ? Ks : Kd;
}

/* the caller's ref for callee ref r; a temporary seen first gets a fresh one */
static Ref
remap(Inl *in, Ref *map, Ref r, Fn *fn)
{
	Tmp *ct;
	Ref nt;

	switch (rtype(r)) {
	case RTmp:
		if (r.val < Tmp0)
			return r;
		if (req(map[r.val], R)) {
			ct = &in->tmp[r.val];
			nt = newtmp("inl", ct->cls, fn);
			fn->tmp[nt.val].sigil_ty = ct->sigil_ty;
			map[r.val] = nt;
		}
		return map[r.val];
	case RCon:
		return newcon(&in->con[r.val], fn);
	default:
		return r;
	}
}

/* do the arguments a[0 .. npar) fit the parameters par, and the call's class the result? */
static int
fits(Inl *in, Ins *a, Ins *call, Ins *par)
{
	uint k;

	for (k = 0; k < in->npar; k++)
		if (par[k].op == Oparc) {
			if (a[k].op != Oargc || rtype(a[k].arg[0]) != RType
			|| typ[a[k].arg[0].val].size != typ[par[k].arg[0].val].size)
				return 0;
		} else if (a[k].op != Oarg || a[k].cls != par[k].cls)
			return 0;
	/* an aggregate result is typed at the call (arg[1]), a scalar is not */
	if ((in->jmp == Jretc) != !req(call->arg[1], R))
		return 0;
	if (!req(call->to, R)) {
		if (in->jmp == Jret0)
			return 0;
		if (call->cls != retcls(in->jmp))
			return 0;
	}
	return 1;
}

static void
addslot(Ins t)
{
	slots = realloc(slots, (nslot + 1) * sizeof(Ins));
	if (!slots)
		die("out of memory");
	slots[nslot++] = t;
}

/* a slot in the caller's entry for a value of type ty */
static Ref
aggslot(Fn *fn, Typ *ty, struct SigilType *st)
{
	Ins t;
	Ref r;
	int al;

	al = ty->align - 2;
	if (al < 0)
		al = 0;
	if (al > 2)
		al = 2;
	r = newtmp("inl", Kl, fn);
	fn->tmp[r.val].sigil_ty = st;
	memset(&t, 0, sizeof t);
	t.op = Oalloc + al;
	t.cls = Kl;
	t.to = r;
	t.arg[0] = getcon(ty->size, fn);
	t.sigil_ty = st;
	addslot(t);
	return r;
}

/* copy the value of type ty at src to dst, appended to nv[0 .. nn): up to
 * AggMax bytes by loads and stores no wider than its alignment (sroa()
 * splits those into the fields), more by a blit */
static void
aggcopy(Fn *fn, Typ *ty, Ref src, Ref dst, Ins **pnv, uint *pnn)
{
	Ins t;
	Ref v, s, d;
	uint64_t off, w;
	int op, st, k, kp;

	/* an address: an aggregate parameter is a w where pointers are 32 bits */
	kp = T.ptrsz == 4 ? Kw : Kl;
	if (ty->size > AggMax) {
		vgrow(pnv, *pnn + 2);
		memset(&t, 0, sizeof t);
		t.op = Oblit0;
		t.arg[0] = src;
		t.arg[1] = dst;
		(*pnv)[(*pnn)++] = t;
		memset(&t, 0, sizeof t);
		t.op = Oblit1;
		t.arg[0] = INT(ty->size);
		(*pnv)[(*pnn)++] = t;
		return;
	}
	for (off = 0; off < ty->size; off += w) {
		w = ty->align >= 3 ? 8 : (uint64_t)1 << ty->align;
		while (off + w > ty->size)
			w /= 2;
		op = w == 1 ? Oloadub : w == 2 ? Oloaduh : Oload;
		st = w == 1 ? Ostoreb : w == 2 ? Ostoreh : w == 4 ? Ostorew : Ostorel;
		k = w == 8 ? Kl : Kw;
		s = src;
		d = dst;
		vgrow(pnv, *pnn + 4);
		if (off) {
			s = newtmp("inl", kp, fn);
			d = newtmp("inl", kp, fn);
			memset(&t, 0, sizeof t);
			t.op = Oadd;
			t.cls = kp;
			t.to = s;
			t.arg[0] = src;
			t.arg[1] = getcon(off, fn);
			(*pnv)[(*pnn)++] = t;
			t.to = d;
			t.arg[0] = dst;
			(*pnv)[(*pnn)++] = t;
		}
		v = newtmp("inl", k, fn);
		memset(&t, 0, sizeof t);
		t.op = op;
		t.anyalias = 1;
		t.cls = k;
		t.to = v;
		t.arg[0] = s;
		(*pnv)[(*pnn)++] = t;
		memset(&t, 0, sizeof t);
		t.op = st;
		t.anyalias = 1;
		t.arg[0] = v;
		t.arg[1] = d;
		(*pnv)[(*pnn)++] = t;
	}
}

/* the aggregate parameters: each gets the callee's own copy, a slot of the
 * caller filled just before the body. A body that changes no memory reads
 * the argument in place */
static void
bindagg(Fn *fn, Inl *in, Ref *map, Ins *a, Ins *par, Ins **pnv, uint *pnn)
{
	uint k;
	Ref s;

	for (k = 0; k < in->npar; k++) {
		if (par[k].op != Oparc || rtype(par[k].to) != RTmp)
			continue;
		if (in->reads) {
			map[par[k].to.val] = a[k].arg[1];
			continue;
		}
		s = aggslot(fn, &typ[par[k].arg[0].val], par[k].sigil_ty);
		map[par[k].to.val] = s;
		aggcopy(fn, &typ[par[k].arg[0].val], a[k].arg[1], s, pnv, pnn);
	}
}

static Ref *
newmap(Fn *fn, Inl *in, Ins *a, Ins *par)
{
	Ref *map;
	uint k;

	fn->ymm |= in->ymm;
	map = emalloc(in->ntmp * sizeof(Ref));
	for (k = 0; k < (uint)in->ntmp; k++)
		map[k] = R;
	for (k = 0; k < in->npar; k++)
		if (rtype(par[k].to) == RTmp && par[k].op != Oparc)
			map[par[k].to.val] = a[k].arg[0];
	return map;
}

/* the copy of callee instruction i: a stack slot goes to the caller's
 * entry block (inl_apply puts it there), anything else into nv */
static void
copyins(Fn *fn, Inl *in, Ref *map, Ins *i, Ins **pnv, uint *pnn)
{
	Ins t;

	t = *i;
	t.to = remap(in, map, i->to, fn);
	t.arg[0] = remap(in, map, i->arg[0], fn);
	t.arg[1] = remap(in, map, i->arg[1], fn);
	if (isalloc(t.op)) {
		addslot(t);
		return;
	}
	/* one more call of a function of this file; a once body is moved, and
	 * its calls with it */
	if (t.op == Ocall && !in->once && rtype(t.arg[0]) == RCon
	&& fn->con[t.arg[0].val].type == CAddr) {
		char *name = str(fn->con[t.arg[0].val].sym.id);
		Priv *pv = priv_find(name, strlen(name));

		if (pv)
			pv->refs++;
	}
	vgrow(pnv, ++*pnn);
	(*pnv)[*pnn - 1] = t;
}

/* the call's result dst is a copy of the aggregate at src: a fresh slot
 * (in the caller's entry), a copy into it, dst its address; appended to
 * nv[0 .. nn) */
static void
retcopy(Fn *fn, Ins *call, Ref src, Ref dst, Ins **pnv, uint *pnn)
{
	Ref slot;
	Ins t;

	slot = aggslot(fn, &typ[call->arg[1].val], call->sigil_ty);
	aggcopy(fn, &typ[call->arg[1].val], src, slot, pnv, pnn);
	vgrow(pnv, *pnn + 1);
	memset(&t, 0, sizeof t);
	t.op = Ocopy;
	t.cls = Kl;
	t.to = dst;
	t.arg[0] = slot;
	t.sigil_ty = call->sigil_ty;
	(*pnv)[(*pnn)++] = t;
}

/* copy a single-block body for the call at nv[nn - npar .. nn) + call; 0
 * when the arguments do not fit the parameters */
static int
inl_one(Fn *fn, Inl *in, Ins **pnv, uint *pnn, Ins *call)
{
	Ins *nv, *a, *i, t;
	Ref *map;
	uint nn;

	nv = *pnv;
	nn = *pnn;
	if (nn < in->npar)
		return 0;
	a = &nv[nn - in->npar];
	if (!fits(in, a, call, in->ins))
		return 0;
	map = newmap(fn, in, a, in->ins);
	a = emalloc((in->npar + 1) * sizeof(Ins));
	memcpy(a, &nv[nn - in->npar], in->npar * sizeof(Ins));
	nn -= in->npar;
	bindagg(fn, in, map, a, in->ins, &nv, &nn);
	free(a);
	for (i = &in->ins[in->npar]; i < &in->ins[in->nins]; i++)
		copyins(fn, in, map, i, &nv, &nn);
	if (!req(call->to, R) && in->blit)
		retcopy(fn, call, remap(in, map, in->ret, fn), call->to, &nv, &nn);
	else if (!req(call->to, R)) {
		memset(&t, 0, sizeof t);
		t.op = Ocopy;
		t.cls = call->cls;
		t.to = call->to;
		t.arg[0] = remap(in, map, in->ret, fn);
		t.arg[1] = R;
		t.sigil_ty = call->sigil_ty;
		vgrow(&nv, ++nn);
		nv[nn - 1] = t;
	}
	free(map);
	*pnv = nv;
	*pnn = nn;
	return 1;
}

/* the phis of s that name `from` as a predecessor name `to` instead */
static void
repred(Blk *s, Blk *from, Blk *to)
{
	Phi *p;
	uint j;

	if (!s)
		return;
	for (p = s->phi; p; p = p->link)
		for (j = 0; j < p->narg; j++)
			if (p->blk[j] == from)
				p->blk[j] = to;
}

/* split b at the call b->ins[k] (its arguments just before it) and splice in
 * a copy of the multi-block body; returns the block holding the rest of b,
 * or 0 when the call does not fit */
static Blk *
inl_multi(Fn *fn, Inl *in, Blk *b, uint k)
{
	Ins *call, *a, *nv, t;
	Ref *map;
	Blk **cb, *cont, *one;
	IBlk *ib;
	IPhi *ip;
	Phi *p, **pp;
	uint n, j, nn, s, nret, ione;
	Ref res, rslot;

	call = &b->ins[k];
	inl_outlined = 0;
	if (k < in->npar)
		return 0;
	a = &b->ins[k - in->npar];
	if (!fits(in, a, call, in->blk[0].ins))
		return 0;
	map = newmap(fn, in, a, in->blk[0].ins);

	cb = emalloc(in->nblk * sizeof(Blk *));
	for (n = 0; n < in->nblk; n++) {
		cb[n] = newblk();
		cb[n]->name = strf(PFn, "inl.%u", ninlblk++);
	}
	cont = newblk();
	cont->name = strf(PFn, "inl.%u", ninlblk++);

	/* cont: the rest of b and b's jump; b's successors now come from cont */
	idup(cont, call + 1, b->nins - k - 1);
	cont->jmp = b->jmp;
	cont->s1 = b->s1;
	cont->s2 = b->s2;
	cont->sw = b->sw;
	cont->nsw = b->nsw;
	repred(cont->s1, b, cont);
	if (cont->s2 != cont->s1)
		repred(cont->s2, b, cont);
	for (n = 0; n < cont->nsw; n++) {
		for (j = 0; j < n; j++)
			if (cont->sw[j] == cont->sw[n])
				break;
		if (j == n && cont->sw[n] != cont->s1 && cont->sw[n] != cont->s2)
			repred(cont->sw[n], b, cont);
	}

	/* the copied blocks; every ret jumps to cont */
	nret = 0;
	for (n = 0; n < in->nblk; n++)
		nret += plainret(in->blk[n].jmp);
	/* an aggregate from several rets, or from memory not its own: every
	 * ret copies it into one slot (a phi of addresses would keep each
	 * ret's slot in memory) */
	rslot = R;
	if (in->jmp == Jretc && !req(call->to, R) && (in->blit || nret > 1))
		rslot = aggslot(fn, &typ[call->arg[1].val], call->sigil_ty);
	one = 0;
	ione = 0;
	for (n = 0; n < in->nblk; n++) {
		ib = &in->blk[n];
		nv = vnew(ib->nins + in->npar + 2, sizeof(Ins), PFn);
		nn = 0;
		if (n == 0)
			bindagg(fn, in, map, a, in->blk[0].ins, &nv, &nn);
		s = n == 0 ? in->npar : 0;
		if (in->pure && ib->jmp == Jhlt && n != 0 && !ib->phi) {
			/* the cold path: the call itself, which fails the same
			 * check and reports the same place, then hlt; one copy of
			 * the report code, not one per inlined call */
			for (j = 0; j < in->npar; j++)
				nv[nn++] = a[j];
			t = *call;
			if (!req(t.to, R)) {
				t.to = newtmp("inl", call->cls, fn);
				fn->tmp[t.to.val].sigil_ty = call->sigil_ty;
			}
			nv[nn++] = t;
			inl_outlined = 1;
		} else
			for (j = s; j < ib->nins; j++)
				copyins(fn, in, map, &ib->ins[j], &nv, &nn);
		if (plainret(ib->jmp)) {
			one = cb[n];
			ione = n;
			if (!req(rslot, R))
				aggcopy(fn, &typ[call->arg[1].val],
					remap(in, map, ib->jarg, fn), rslot, &nv, &nn);
		}
		/* one ret: the result is a copy at its end */
		idup(cb[n], nv, nn);
		pp = &cb[n]->phi;
		for (ip = ib->phi; ip; ip = ip->link) {
			p = alloc(sizeof *p);
			p->to = remap(in, map, ip->to, fn);
			p->cls = ip->cls;
			p->sigil_ty = ip->sigil_ty;
			p->narg = ip->narg;
			p->arg = vnew(ip->narg, sizeof p->arg[0], PFn);
			p->blk = vnew(ip->narg, sizeof p->blk[0], PFn);
			for (j = 0; j < ip->narg; j++) {
				p->arg[j] = remap(in, map, ip->arg[j], fn);
				p->blk[j] = cb[ip->blk[j]];
			}
			p->link = 0;
			*pp = p;
			pp = &p->link;
		}
		if (plainret(ib->jmp)) {
			cb[n]->jmp.type = Jjmp;
			cb[n]->jmp.arg = R;
			cb[n]->s1 = cont;
		} else {
			cb[n]->jmp.type = ib->jmp;
			cb[n]->jmp.arg = remap(in, map, ib->jarg, fn);
			cb[n]->s1 = ib->s1 >= 0 ? cb[ib->s1] : 0;
			cb[n]->s2 = ib->s2 >= 0 ? cb[ib->s2] : 0;
			if (ib->nsw) {
				cb[n]->sw = vnew(ib->nsw, sizeof(Blk *), PFn);
				cb[n]->nsw = ib->nsw;
				for (j = 0; j < ib->nsw; j++)
					cb[n]->sw[j] = cb[ib->sw[j]];
			}
		}
	}
	/* the result: the shared slot, a copy after the one ret, or a phi over
	 * all of them */
	res = call->to;
	if (!req(call->to, R)) {
		if (!req(rslot, R)) {
			memset(&t, 0, sizeof t);
			t.op = Ocopy;
			t.cls = Kl;
			t.to = res;
			t.arg[0] = rslot;
			t.sigil_ty = call->sigil_ty;
			nv = vnew(cont->nins + 1, sizeof(Ins), PFn);
			nv[0] = t;
			memcpy(nv + 1, cont->ins, cont->nins * sizeof(Ins));
			idup(cont, nv, cont->nins + 1);
		} else if (nret == 1) {
			memset(&t, 0, sizeof t);
			t.op = Ocopy;
			t.cls = call->cls;
			t.to = res;
			t.arg[0] = remap(in, map, in->blk[ione].jarg, fn);
			t.arg[1] = R;
			t.sigil_ty = call->sigil_ty;
			nv = vnew(one->nins + 1, sizeof(Ins), PFn);
			memcpy(nv, one->ins, one->nins * sizeof(Ins));
			nv[one->nins] = t;
			idup(one, nv, one->nins + 1);
		} else {
			p = alloc(sizeof *p);
			p->to = res;
			p->cls = call->cls;
			p->sigil_ty = call->sigil_ty;
			p->narg = nret;
			p->arg = vnew(nret, sizeof p->arg[0], PFn);
			p->blk = vnew(nret, sizeof p->blk[0], PFn);
			j = 0;
			for (n = 0; n < in->nblk; n++)
				if (plainret(in->blk[n].jmp)) {
					p->arg[j] = remap(in, map, in->blk[n].jarg, fn);
					p->blk[j] = cb[n];
					j++;
				}
			p->link = cont->phi;
			cont->phi = p;
		}
	}

	/* b: up to the arguments, then the copied entry */
	b->nins = k - in->npar;
	b->jmp.type = Jjmp;
	b->jmp.arg = R;
	b->s1 = cb[0];
	b->s2 = 0;
	b->sw = 0;
	b->nsw = 0;
	cont->link = b->link;
	for (n = 0; n < in->nblk; n++)
		cb[n]->link = n + 1 < in->nblk ? cb[n + 1] : cont;
	b->link = cb[0];
	fn->nblk += in->nblk + 1;
	free(cb);
	free(map);
	return cont;
}

/* may the caller (size instructions, grown so far) take in's body; counts
 * it when so (a copy that does not fit after all costs nothing more than
 * a smaller budget) */
static int budget(uint, uint, uint *);

/* a once body goes in while the caller stays under InlCeil */
static int
budget1(Inl *in, uint cost, uint size, uint *grown, int loop)
{
	if (in->once) {
		if (size + *grown + cost > InlCeil)
			return 0;
		*grown += cost;
		return 1;
	}
	if (in->fp && cost <= InlFp && size + *grown + cost <= InlCeil) {
		*grown += cost;
		return 1;
	}
	/* a large body that only constant arguments make small enough, with a
	 * loop of its own, called from a loop: the call costs little beside the
	 * turns, and loopvec() knows the loop better alone (linpack's daxpy in
	 * dgefa ran as scalar code, twice as slow) */
	if (in->big && cost < in->cost && in->loops && loop && !skip("inlloops"))
		return 0;
	/* a loop's calls (InlLoop) may triple the caller: at twice, the
	 * last loop of a function with several went without */
	if (loop && cost <= InlLoop
	&& *grown + cost <= (size > 4 * InlGrow ? 2 * size : 4 * InlGrow)
	&& size + *grown + cost <= InlCeil) {
		*grown += cost;
		return 1;
	}
	if (in->loops && cost <= InlTiny)
		cost = InlTiny + 1;
	return budget(cost, size, grown);
}

static int
budget(uint cost, uint size, uint *grown)
{
	uint lim = size / 2 > InlGrow ? size / 2 : InlGrow;

	if (cost > InlTiny
	&& (*grown + cost > lim || size + *grown + cost > InlCeil))
		return 0;
	*grown += cost;
	return 1;
}

/* the callee's constant for r under known[] (callee temporaries the
 * constant arguments decide), or 0 */
static Con *
spec_con(Inl *in, Con *known, char *isk, Ref r)
{
	if (rtype(r) == RCon && in->con[r.val].type == CBits)
		return &in->con[r.val];
	if (rtype(r) == RTmp && r.val >= Tmp0 && isk[r.val])
		return &known[r.val];
	return 0;
}

/* fold the instructions of n ins whose arguments are known; the others
 * are counted */
static uint
spec_ins(Inl *in, Con *known, char *isk, Ins *i, uint n, int *chg)
{
	Con *l, *r, z, c;
	uint cost = 0;

	memset(&z, 0, sizeof z);
	z.type = CBits;
	for (; n--; i++) {
		if (i->op == Opar || i->op == Onop)
			continue;
		if (rtype(i->to) == RTmp && isk[i->to.val])
			continue;
		if (optab[i->op].canfold && (i->cls == Kw || i->cls == Kl)
		&& rtype(i->to) == RTmp
		&& (l = spec_con(in, known, isk, i->arg[0]))
		&& (req(i->arg[1], R) ? (r = &z) : (r = spec_con(in, known, isk, i->arg[1])))
		&& !foldint(&c, i->op, i->cls == Kl, l, r) && c.type == CBits) {
			if (i->cls == Kw)
				c.bits.i &= 0xffffffff;
			known[i->to.val] = c;
			isk[i->to.val] = 1;
			*chg = 1;
			continue;
		}
		if (i->op == Ocopy && rtype(i->to) == RTmp
		&& (l = spec_con(in, known, isk, i->arg[0]))) {
			known[i->to.val] = *l;
			isk[i->to.val] = 1;
			*chg = 1;
			continue;
		}
		if (i->op != Ocopy)
			cost++;
	}
	return cost;
}

/*
 * what in's body costs at a call whose arguments are a[0 .. npar) (in the
 * caller fn): the parameters with constant arguments are known, then every
 * instruction whose arguments are known folds, and a jnz on a known value
 * leaves one successor; the count is of the instructions left in the
 * blocks still reached (hlt blocks aside). -1u when no argument is a
 * constant (nothing to specialise)
 */
/* the constant an argument is (through copies: after ssa() a constant
 * argument is a temporary copied from it), else r */
static Ref
argcon(Fn *fn, Ref r)
{
	int n;
	Tmp *t;

	for (n = 0; n < 4 && rtype(r) == RTmp && r.val >= Tmp0; n++) {
		t = &fn->tmp[r.val];
		if (t->ndef != 1 || !t->def || t->def->op != Ocopy || !req(t->def->to, r))
			break;
		r = t->def->arg[0];
	}
	return r;
}

static uint
spec_cost(Fn *fn, Inl *in, Ins *a)
{
	Con *known;
	char *isk, *reach;
	Ins *par;
	uint k, cost, pass, nb;
	int chg, anyc;

	par = in->nblk ? in->blk[0].ins : in->ins;
	known = emalloc(in->ntmp * sizeof(Con));
	isk = emalloc(in->ntmp);
	memset(isk, 0, in->ntmp);
	anyc = 0;
	for (k = 0; k < in->npar; k++) {
		Ref r = argcon(fn, a[k].arg[0]);
		if (par[k].op != Oparc && rtype(r) == RCon && fn->con[r.val].type == CBits
		&& rtype(par[k].to) == RTmp) {
			known[par[k].to.val] = fn->con[r.val];
			isk[par[k].to.val] = 1;
			anyc = 1;
		}
	}
	cost = -1u;
	if (!anyc)
		goto out;
	if (!in->nblk) {
		chg = 0;
		cost = spec_ins(in, known, isk, in->ins, in->nins, &chg);
		goto out;
	}
	nb = in->nblk;
	reach = emalloc(nb);
	/* known values only grow: a few passes reach the fixpoint (the
	 * blocks are in layout order, mostly forward) */
	for (pass = 0; pass < 4; pass++) {
		memset(reach, 0, nb);
		reach[0] = 1;
		cost = 0;
		chg = 0;
		for (k = 0; k < nb; k++) {
			IBlk *ib = &in->blk[k];
			Con *jc;
			if (!reach[k])
				continue;
			if (ib->jmp == Jhlt)
				continue;
			if (ib->cold) {
				if (ib->s1 >= 0)
					reach[ib->s1] = 1;
				if (ib->s2 >= 0)
					reach[ib->s2] = 1;
				continue;
			}
			cost += spec_ins(in, known, isk, ib->ins, ib->nins, &chg);
			for (IPhi *p = ib->phi; p; p = p->link)
				cost++;
			if (ib->jmp == Jjnz && (jc = spec_con(in, known, isk, ib->jarg))) {
				int t = jc->bits.i != 0 ? ib->s1 : ib->s2;
				if (t >= 0)
					reach[t] = 1;
				continue;
			}
			if (ib->s1 >= 0)
				reach[ib->s1] = 1;
			if (ib->s2 >= 0)
				reach[ib->s2] = 1;
			for (uint w = 0; w < ib->nsw; w++)
				reach[ib->sw[w]] = 1;
		}
		if (!chg)
			break;
	}
	free(reach);
out:
	free(known);
	free(isk);
	return cost;
}

/* the instructions in adds at this call, or -1u when it must not go in */
static uint
callcost(Fn *fn, Inl *in, Ins *a, int loop)
{
	Priv *pv;
	uint c;

	if (in->evalonly)
		return -1u;
	if (optlevel < 2 && in->avail && (in->big || in->nblk || in->cost > InlO1Avail))
		return -1u;
	if (!in->big)
		return in->cost;
	if (loop && in->cost <= InlLoop && in->nblk <= 2 * InlBlk
	&& (pv = priv_find(in->name, strlen(in->name))) && pv->refs <= InlRefs
	&& !skip("inlloop"))
		return in->cost;
	c = spec_cost(fn, in, a);
	if (c == -1u || c > (in->nblk ? InlHot : InlMax))
		return -1u;
	if (getenv("SIGIL_INLDBG"))
		fprintf(stderr, "inl spec %s into %s: %u -> %u\n", in->name, fn->name, in->cost, c);
	return c;
}

/* A small function with several callers in front of a big one it alone calls
 * (a map's put before the put that may grow): taking the body in would make
 * the wrapper too big to go into its own callers, which is worth more than
 * the call saved (LLVM's Inliner.cpp, shouldBeDeferred). */
static int
deferred(Fn *fn, Inl *in, uint cc)
{
	Priv *pv;
	Blk *b;
	Ins *i;
	uint n;

	if (!in->once || cc <= InlHot || !inl_eligible(fn) || skip("inldefer"))
		return 0;
	pv = priv_find(fn->name, strlen(fn->name));
	if (!pv || pv->refs < 2)
		return 0;
	n = 0;
	for (b = fn->start; b; b = b->link)
		if (!coldblk(fn, b))
			for (i = b->ins; i < &b->ins[b->nins]; i++)
				n += i->op != Onop && i->op != Ocopy;
	return n <= 3 * InlHot; /* not simplified yet */
}

/* returns 1 when some copied body brought stack slots along */
int
inl_apply(Fn *fn)
{
	Blk *b, *c, *d;
	Ins *i, *nv;
	Inl *in;
	uint nn, k, size, grown, cc;
	int any, here, multi, mem, nest;
	Blk *stop[InlNest], *bigend;

	if (gflag || !inls)
		return 0;
	if (optlevel >= 2)
		fillloop(fn);
	else
		for (b = fn->start; b; b = b->link)
			b->loop = 1;
	any = optlevel >= 2 && !skip("consteval") && consteval(fn);
	multi = 0;
	size = 0;
	for (b = fn->start; b; b = b->link)
		size += b->nins;
	grown = 0;
	/* multi-block bodies first: each splits b, and the scan goes on in the
	 * part after the call; in a loop the copied blocks come first */
	nest = 0;
	bigend = 0;
	for (b = fn->start; b; b = b->link) {
		while (nest && b == stop[nest - 1])
			nest--;
		if (b == bigend)
			bigend = 0;
		if (nest && b->jmp.type == Jhlt)
			continue;
		for (k = 0; k < b->nins; k++) {
			i = &b->ins[k];
			if (i->op == Ocall && (in = inl_find(fn, i->arg[0]))
			&& in->nblk && strcmp(in->name, fn->name) != 0
			&& k >= in->npar && !(nest && in->once)
			&& (k == in->npar || !isarg(b->ins[k - in->npar - 1].op))
			&& (cc = callcost(fn, in, &b->ins[k - in->npar], b->loop > 1 && !bigend)) != -1u
			&& !deferred(fn, in, cc)
			&& budget1(in, cc, size, &grown, b->loop > 1 && !bigend)
			&& (c = inl_multi(fn, in, b, k))) {
				multi = 1;
				if (getenv("SIGIL_INLDBG"))
					fprintf(stderr, "inl put %s cost %u%s\n", in->name, cc, inl_outlined ? " outlined" : "");
				if (!inl_outlined)
					inl_unref(in->name);
				for (d = b; d != c; d = d->link)
					d->link->loop = b->loop;
				/* the big calls such a body makes are its rare way */
				if (b->loop > 1 && !bigend && in->big && !in->once)
					bigend = c;
				if (b->loop > 1 && nest < InlNest && !skip("inlnest"))
					stop[nest++] = c;
				else
					while (b->link != c)
						b = b->link;
				break;
			}
		}
	}
	for (b = fn->start; b; b = b->link) {
		nv = vnew(b->nins + 8, sizeof(Ins), PFn);
		nn = 0;
		here = 0;
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			if (i->op == Ocall && (in = inl_find(fn, i->arg[0]))
			&& !in->nblk && strcmp(in->name, fn->name) != 0
			&& nn >= in->npar
			/* exactly the callee's arguments: a variadic call's argv
			 * marker (an old-style C declaration) would be left */
			&& (nn == in->npar || !isarg(nv[nn - in->npar - 1].op))
			&& (cc = callcost(fn, in, &nv[nn - in->npar], b->loop > 1)) != -1u
			&& !deferred(fn, in, cc)
			&& budget1(in, cc, size, &grown, b->loop > 1) && inl_one(fn, in, &nv, &nn, i)) {
				any = here = 1;
				if (getenv("SIGIL_INLDBG"))
					fprintf(stderr, "inl put %s cost %u\n", in->name, cc);
				inl_unref(in->name);
				continue;
			}
			vgrow(&nv, ++nn);
			nv[nn - 1] = *i;
		}
		if (here) {
			idup(b, nv, nn);
			b->nins = nn;
		}
	}
	mem = nslot != 0;
	/* the copied stack slots: after the parameters of the entry block */
	if (nslot) {
		any = 1;
		b = fn->start;
		for (k = 0; k < b->nins && ispar(b->ins[k].op); k++)
			;
		nv = vnew(b->nins + nslot, sizeof(Ins), PFn);
		memcpy(nv, b->ins, k * sizeof(Ins));
		memcpy(nv + k, slots, nslot * sizeof(Ins));
		memcpy(nv + k + nslot, b->ins + k, (b->nins - k) * sizeof(Ins));
		idup(b, nv, b->nins + nslot);
		nslot = 0;
	}
	if (multi) {
		fillcfg(fn);
		filldom(fn);
		fillfron(fn);
	}
	if (any || multi)
		filluse(fn);
	return mem;
}

/*
 * Callees first. A function is inlined only into the functions after it,
 * and producers emit callers first (sigc: the program, then its imports;
 * generic methods newest first). Before a sigIL file is parsed its text is
 * reordered: each function after the functions it calls (a depth-first
 * post-order of the call graph, from the functions in file order, so
 * functions with no calls between them keep their order). Lines outside
 * functions stay where they were relative to the first function (all
 * before it go first, all after it go last).
 */
typedef struct RFn RFn;
struct RFn {
	char *s, *e;       /* the text, header line to closing brace's line */
	int ls, le;        /* the original lines of s and e */
	char *name;
	uint nname;
	uint *callee;
	uint ncallee;
	int state;         /* 0 unvisited, 1 on the stack, 2 done */
	uint next;         /* the hash chain */
};

static uint
rhash(char *s, uint n)
{
	uint h = 2166136261u;
	while (n--)
		h = (h ^ (uchar)*s++) * 16777619u;
	return h;
}

static char *
lineend(char *p, char *e)
{
	while (p < e && *p != '\n')
		p++;
	return p < e ? p + 1 : e;
}

/* the function a header line names: the @name directly followed by ( (a
 * return type may hold parentheses, ptr(void), or an @type, @S.V3) */
static int
fnname(char *s, char *le, char **pn, uint *pl)
{
	char *p, *q;

	for (p = s; p < le; p++) {
		if (*p != '@')
			continue;
		for (q = p + 1; q < le && *q != '(' && *q != ' ' && *q != ',' && *q != ')'; q++)
			;
		if (q < le && *q == '(' && q > p + 1) {
			*pn = p + 1;
			*pl = q - p - 1;
			return 1;
		}
	}
	return 0;
}

static int
hasword(char *s, char *le, char *w)
{
	size_t n = strlen(w);
	char *p;

	for (p = s; p + n <= le; p++)
		if (memcmp(p, w, n) == 0 && (p == s || p[-1] == ' '))
			return 1;
	return 0;
}

static int
isfnhead(char *s, char *le)
{
	char *p;
	uint n;
	char *q;

	if (s >= le || *s == ' ' || *s == '\t' || *s == '#' || *s == '}')
		return 0;
	for (p = s; p + 5 <= le; p++)
		if (memcmp(p, "func ", 5) == 0 && (p == s || p[-1] == ' '))
			break;
	if (p + 5 > le)
		return 0;
	q = le;
	while (q > s && (q[-1] == '\n' || q[-1] == ' ' || q[-1] == '\r'))
		q--;
	if (q == s || q[-1] != '{')
		return 0;
	return fnname(s, le, &p, &n);
}

/* where each top-level function and data definition was in the original
 * text, for inl_orig_before (the parser's "defined already?" questions keep
 * their answers from before the reordering) */
static struct { char *name; uint nname; size_t off; uint next; int isfn; } *orig;
static uint norig, corig, *orighead, norighead;

static void
orig_add(char *name, uint n, size_t off, int isfn)
{
	if (norig == corig) {
		corig = corig ? 2 * corig : 1024;
		orig = realloc(orig, corig * sizeof *orig);
		if (!orig)
			die("out of memory");
	}
	orig[norig].name = emalloc(n);
	memcpy(orig[norig].name, name, n);
	orig[norig].nname = n;
	orig[norig].off = off;
	orig[norig].isfn = isfn;
	norig++;
}


/* the names by hash, once they are all in (a later duplicate wins) */
static void
orig_index(void)
{
	uint k, h;

	free(orighead);
	norighead = 1;
	while (norighead < 2 * norig)
		norighead *= 2;
	orighead = emalloc(norighead * sizeof *orighead);
	for (k = 0; k < norighead; k++)
		orighead[k] = -1u;
	for (k = 0; k < norig; k++) {
		h = rhash(orig[k].name, orig[k].nname) & (norighead - 1);
		orig[k].next = orighead[h];
		orighead[h] = k;
	}
}

static int
orig_find(char *name, size_t *off, int *isfn)
{
	uint k, n = strlen(name);

	if (!orighead)
		return 0;
	for (k = orighead[rhash(name, n) & (norighead - 1)]; k != -1u; k = orig[k].next)
		if (orig[k].nname == n && memcmp(orig[k].name, name, n) == 0) {
			*off = orig[k].off;
			*isfn = orig[k].isfn;
			return 1;
		}
	return 0;
}

/* 1 when sym was defined before function fn in the original text of the
 * file being parsed, 0 when after, -1 when the reordering does not know;
 * with onlyfn, a data symbol is never "a function defined before" */
int
inl_orig_before(char *fn, char *sym, int onlyfn)
{
	size_t a, b;
	int fa, fb;

	if (!norig || !fn || !sym || !orig_find(fn, &a, &fa) || !orig_find(sym, &b, &fb))
		return -1;
	if (onlyfn && !fb)
		return 0;
	return b < a;
}

/* `data @name` / `pub data @name ...`: the name */
static int
dataname(char *s, char *le, char **pn, uint *pl)
{
	char *p, *q;

	for (p = s; p + 5 <= le; p++)
		if (memcmp(p, "data ", 5) == 0 && (p == s || p[-1] == ' '))
			break;
	if (p + 5 > le)
		return 0;
	for (p += 5; p < le && *p == ' '; p++)
		;
	if (p >= le || *p != '@')
		return 0;
	for (q = ++p; q < le && *q != ' ' && *q != '=' && *q != '\n'; q++)
		;
	*pn = p;
	*pl = q - p;
	return *pl > 0;
}

/* the original line of each line of the reordered text (1-based), so
 * reports and -g keep the file's own line numbers */
static int *lmap, nlmap, olmap, nlmapcur;

static char *
remit(char *o, char *src, size_t n, int line)
{
	size_t i;

	memcpy(o, src, n);
	lmap[nlmapcur] = line;
	for (i = 0; i < n; i++)
		if (src[i] == '\n' && nlmapcur + 1 < olmap)
			lmap[++nlmapcur] = ++line;
	return o + n;
}

int
inl_mapline(int l)
{
	return lmap && l >= 1 && l < nlmap ? lmap[l] : l;
}

FILE *
inl_reorder(FILE *f, ParseMode mode)
{
	char *buf, *p, *e, *le, *out, *o, *first, *last;
	size_t len, cap, n;
	RFn *fn;
	uint nfn, cfn, *head, nhead, k, j, *stk, nstk, *ord, nord;
	FILE *mf;

	cap = 1 << 16;
	len = 0;
	buf = emalloc(cap);
	while ((n = fread(buf + len, 1, cap - len, f)) > 0) {
		len += n;
		if (len == cap) {
			cap *= 2;
			buf = realloc(buf, cap);
			if (!buf)
				die("out of memory");
		}
	}
	e = buf + len;
	free(lmap);
	lmap = 0;
	nlmap = 0;
	nfn = 0;
	cfn = 256;
	fn = emalloc(cfn * sizeof *fn);
	first = last = 0;
	for (k = 0; k < norig; k++)
		free(orig[k].name);
	norig = 0;
	int pline = 1;
	for (p = buf; p < e;) {
		le = lineend(p, e);
		if (!isfnhead(p, le)) {
			char *dn;
			uint dl;
			if (*p != ' ' && *p != '\t' && *p != '#' && *p != '/' && hasword(p, le, "func ")) {
				nfn = 0; /* a header not understood: leave the file alone */
				break;
			}
			if (*p != ' ' && *p != '\t' && dataname(p, le, &dn, &dl))
				orig_add(dn, dl, p - buf, 0);
			if (mode == PM_Avail && *p == 'a' && (memcmp(p, "avail type ", 11 < le - p ? 11 : le - p) == 0
			|| memcmp(p, "avail const ", 12 < le - p ? 12 : le - p) == 0)) {
				char *a = memchr(p, '@', le - p), *q;
				if (a) {
					for (q = ++a; q < le && *q != ' ' && *q != '=' && *q != ';'; q++)
						;
					atxt_add(a, q - a, p, le, 0);
				}
			}
			p = le;
			pline++;
			continue;
		}
		/* the body runs to the next line that is exactly "}" */
		char *q = le;
		int qline = pline + 1;
		while (q < e && !(q[0] == '}' && (q + 1 == e || q[1] == '\n' || q[1] == '\r'))) {
			q = lineend(q, e);
			qline++;
		}
		if (q >= e) {
			nfn = 0; /* not the shape expected: leave it alone */
			break;
		}
		q = lineend(q, e);
		qline++;
		if (nfn == cfn) {
			cfn *= 2;
			fn = realloc(fn, cfn * sizeof *fn);
			if (!fn)
				die("out of memory");
		}
		memset(&fn[nfn], 0, sizeof fn[nfn]);
		fn[nfn].s = p;
		fn[nfn].e = q;
		fn[nfn].ls = pline;
		fn[nfn].le = qline;
		fnname(p, le, &fn[nfn].name, &fn[nfn].nname);
		orig_add(fn[nfn].name, fn[nfn].nname, p - buf, 1);
		if (mode == PM_Avail)
			atxt_add(fn[nfn].name, fn[nfn].nname, p, q, 1);
		if (!first)
			first = p;
		last = q;
		nfn++;
		p = q;
		pline = qline;
	}
	if (f != stdin)
		fclose(f);
	if (nfn < 2) {
		for (k = 0; k < norig; k++)
			free(orig[k].name);
		norig = 0;
		free(orighead);
		orighead = 0;
		free(fn);
		if (!len)
			buf[len++] = '\n';
		{
			char *nb = realloc(buf, len + 1);  /* cap may be 2 len */
			if (nb)
				buf = nb;
		}
		mf = fmemopen(buf, len, "r");
		if (!mf)
			die("fmemopen failed");
		free(rout);
		rout = buf;  /* freed once parsed (inl_reorder_done) */
		routn = len;
		routf = mf;
		return mf;
	}
	orig_index();
	if (mode != PM_Avail) {
		/* the text stays for inl_write (--inl-out): xbuf takes over
		 * the text read in (no copy; shrunk to len at the end) */
		free(xbuf);
		free(xfn);
		xbuf = buf;
		xlen = len;
		nxfn = nfn;
		nxkept = 0;
		xfn = emalloc(nfn * sizeof *xfn);
		for (k = 0; k < nfn; k++) {
			xfn[k].s = xbuf + (fn[k].s - buf);
			xfn[k].e = xbuf + (fn[k].e - buf);
			xfn[k].name = xbuf + (fn[k].name - buf);
			xfn[k].nname = fn[k].nname;
		}
		priv_count(nfn);
	}
	/* names */
	nhead = 1;
	while (nhead < 2 * nfn)
		nhead *= 2;
	head = emalloc(nhead * sizeof *head);
	for (k = 0; k < nhead; k++)
		head[k] = -1u;
	for (k = 0; k < nfn; k++) {
		uint h = rhash(fn[k].name, fn[k].nname) & (nhead - 1);
		fn[k].next = head[h];
		head[h] = k;
	}
	/* callees: every `call ... @name(` in the body */
	for (k = 0; k < nfn; k++) {
		uint ccap = 0;
		for (p = lineend(fn[k].s, fn[k].e); p < fn[k].e; p = le) {
			char *c, *at, *nm;
			le = lineend(p, fn[k].e);
			for (c = p; c + 5 <= le; c++)
				if (memcmp(c, "call ", 5) == 0)
					break;
			if (c + 5 > le)
				continue;
			for (at = c + 5; at < le && *at != '@' && *at != '%' && *at != '('; at++)
				;
			/* the callee is the first @name directly followed by ( */
			for (; at < le; at++) {
				if (*at != '@')
					continue;
				nm = at + 1;
				for (c = nm; c < le && *c != '(' && *c != ' ' && *c != ','; c++)
					;
				if (c < le && *c == '(') {
					uint l = c - nm, h = rhash(nm, l) & (nhead - 1), t;
					for (t = head[h]; t != -1u; t = fn[t].next)
						if (fn[t].nname == l && memcmp(fn[t].name, nm, l) == 0)
							break;
					if (t != -1u && t != k) {
						if (fn[k].ncallee == ccap) {
							ccap = ccap ? 2 * ccap : 8;
							fn[k].callee = realloc(fn[k].callee, ccap * sizeof(uint));
							if (!fn[k].callee)
								die("out of memory");
						}
						fn[k].callee[fn[k].ncallee++] = t;
					}
					break;
				}
			}
		}
	}
	/* post-order, iteratively: stk holds function indices, the position
	 * in each one's callee list is kept in its `next` (no longer needed) */
	stk = emalloc(nfn * sizeof *stk);
	ord = emalloc(nfn * sizeof *ord);
	nord = 0;
	for (k = 0; k < nfn; k++)
		fn[k].next = 0;
	for (k = 0; k < nfn; k++) {
		if (fn[k].state)
			continue;
		nstk = 0;
		stk[nstk++] = k;
		fn[k].state = 1;
		while (nstk) {
			RFn *t = &fn[stk[nstk - 1]];
			if (t->next < t->ncallee) {
				j = t->callee[t->next++];
				if (!fn[j].state) {
					fn[j].state = 1;
					stk[nstk++] = j;
				}
				continue;
			}
			t->state = 2;
			ord[nord++] = stk[--nstk];
		}
	}
	out = emalloc(len + 1);
	o = out;
	/* the lines before the first function, between functions, then the
	 * functions in order, then the lines after the last one */
	olmap = pline + 2;
	lmap = emalloc(olmap * sizeof *lmap);
	nlmapcur = 1;
	o = remit(o, buf, first - buf, 1);
	for (k = 0; k + 1 < nfn; k++)
		o = remit(o, fn[k].e, fn[k + 1].s - fn[k].e, fn[k].le);
	for (k = 0; k < nord; k++) {
		RFn *t = &fn[ord[k]];
		o = remit(o, t->s, t->e - t->s, t->ls);
	}
	o = remit(o, last, e - last, fn[nfn - 1].le);
	nlmap = nlmapcur + 1;
	for (k = 0; k < nfn; k++)
		free(fn[k].callee);
	free(fn);
	free(head);
	free(stk);
	free(ord);
	if (mode == PM_Avail)
		free(buf);
	else {
		/* buf is xbuf: give back the doubling's spare room */
		uintptr_t ob = (uintptr_t)buf;
		char *nb = realloc(buf, len + 1);
		if (nb && (uintptr_t)nb != ob) {
			for (k = 0; k < nxfn; k++) {
				xfn[k].s = nb + ((uintptr_t)xfn[k].s - ob);
				xfn[k].e = nb + ((uintptr_t)xfn[k].e - ob);
				xfn[k].name = nb + ((uintptr_t)xfn[k].name - ob);
			}
			for (k = 0; k < npriv; k++) {
				priv[k].s = nb + ((uintptr_t)priv[k].s - ob);
				priv[k].e = nb + ((uintptr_t)priv[k].e - ob);
			}
		}
		if (nb)
			xbuf = nb;
	}
	if (getenv("SIGIL_REORDER_DUMP")) {
		FILE *df = fopen(getenv("SIGIL_REORDER_DUMP"), "w");
		fwrite(out, 1, o - out, df);
		fclose(df);
	}
	mf = fmemopen(out, o - out, "r");
	if (!mf)
		die("fmemopen failed");
	free(rout);
	rout = out;
	routn = o - out;
	routf = mf;
	return mf;
}

/* the text behind f, if f is the stream inl_reorder made: the caller
 * takes the buffer over (malloc'd, n bytes) and does not read f */
char *
inl_reorder_take(FILE *f, size_t *n)
{
	char *p;

	if (!f || f != routf || !rout)
		return 0;
	p = rout;
	*n = routn;
	rout = 0;
	routf = 0;
	return p;
}

/* the reordered text, once the parser has read it (inl_reorder's stream
 * is closed) */
void
inl_reorder_done(void)
{
	free(rout);
	rout = 0;
	routf = 0;
}

/* ── --inl-out: the bodies other modules may inline ───────────────────────
 *
 * Each function inl_capture kept whose header is `pub func` (not weak: a
 * generic instance is in every object that uses it; not noinline) and
 * whose body names nothing private to this file (a non-pub function, a
 * thread-local) is written as `avail pub func`, with every `type` and
 * `const` of the file as `avail type` / `avail const` and without its
 * `loc` lines (their file ids are this file's). An importer passes the
 * file to sigil with --avail: the bodies go into its calls, and the
 * functions stay this module's (book 18.12). */

static int
xfind(char *nm, uint l)
{
	uint k;

	for (k = 0; k < nxfn; k++)
		if (xfn[k].nname == l && memcmp(xfn[k].name, nm, l) == 0)
			return k;
	return -1;
}

static int
haspfx(char *s, char *e, char *w)
{
	size_t n = strlen(w);
	return (size_t)(e - s) >= n && memcmp(s, w, n) == 0;
}

/* does this file declare type or const @nm..l itself */
static int
xowntype(char *nm, uint l)
{
	char *p, *le, *e = xbuf + xlen;

	for (p = xbuf; p < e; p = le) {
		le = lineend(p, e);
		if (haspfx(p, le, "type @") && (uint)(le - p) > 6 + l
		&& memcmp(p + 6, nm, l) == 0 && p[6 + l] == ' ')
			return 1;
		if (haspfx(p, le, "const ")) {
			char *a = memchr(p, '@', le - p);
			if (a && (uint)(le - a) > l + 1 && memcmp(a + 1, nm, l) == 0 && a[1 + l] == ' ')
				return 1;
		}
	}
	return 0;
}

/* is @nm..l private to this file: a non-pub function, or thread data */
static int
xprivate(char *nm, uint l, char **tls, uint ntls)
{
	int k = xfind(nm, l);
	uint t;

	if (k >= 0)
		return !haspfx(xfn[k].s, xfn[k].e, "pub func ");
	for (t = 0; t < ntls; t++)
		if (strlen(tls[t]) == l && memcmp(tls[t], nm, l) == 0)
			return 1;
	return 0;
}

/* mark (out = 1) the avail texts named in s[0, n), and those they name;
 * a name this file defines itself is its own, never carried */
static void
acarry(char *s, size_t n)
{
	char *a, *q, *e = s + n;
	uint k;

	for (a = s; a < e; a++) {
		if (*a != '@')
			continue;
		for (q = a + 1; q < e && *q != ' ' && *q != '(' && *q != ',' && *q != ')' && *q != ';' && *q != ':' && *q != '\n' && *q != '}'; q++)
			;
		uint l = q - a - 1;
		for (k = 0; l && k < natxt; k++)
			if (!atxt[k].out && strlen(atxt[k].name) == l && memcmp(atxt[k].name, a + 1, l) == 0
			&& !(atxt[k].isfn ? xfind(a + 1, l) >= 0 : xowntype(a + 1, l))) {
				atxt[k].out = 1;
				acarry(atxt[k].text, strlen(atxt[k].text));
			}
		a = q - 1;
	}
}

void
inl_write(char *path, int empty)
{
	FILE *o;
	char *p, *le, *e, **tls = 0;
	uint k, ntls = 0;

	o = fopen(path, "w");
	if (!o)
		die("cannot open '%s' for writing", path);
	if (empty || !xbuf || !nxkept) {
		fclose(o);
		return;
	}
	e = xbuf + xlen;
	/* the thread-locals: `thread data @x` and `thread @x` lines */
	for (p = xbuf; p < e; p = le) {
		le = lineend(p, e);
		if (haspfx(p, le, "thread ") || haspfx(p, le, "static thread ")) {
			char *a = memchr(p, '@', le - p), *q;
			if (!a)
				continue;
			for (q = ++a; q < le && *q != ' ' && *q != '=' && *q != ';' && *q != '\n'; q++)
				;
			tls = realloc(tls, (ntls + 1) * sizeof *tls);
			tls[ntls] = emalloc(q - a + 1);
			memcpy(tls[ntls], a, q - a);
			tls[ntls++][q - a] = 0;
		}
	}
	fputs("# sigil inlinable bodies (--inl-out)\n", o);
	/* the kept bodies first, into a buffer: what they name decides which
	 * avail bodies and types go along */
	char *kb = 0;
	size_t kn = 0;
	FILE *ko = open_memstream(&kb, &kn);
	if (!ko)
		die("out of memory");
	for (p = xbuf; p < e; p = le) {
		le = lineend(p, e);
		if (haspfx(p, le, "type ") || haspfx(p, le, "const ")) {
			fputs("avail ", o);
			fwrite(p, 1, le - p, o);
			if (le[-1] != '\n')
				fputc('\n', o);
		}
	}
	for (k = 0; k < nxkept; k++) {
		int f = xfind(xkept[k], strlen(xkept[k]));
		char *s, *fe, *a, *q;
		int ok;

		if (f < 0)
			continue;
		s = xfn[f].s;
		fe = xfn[f].e;
		if (!haspfx(s, fe, "pub func "))
			continue;
		ok = 1;
		for (a = lineend(s, fe); ok && a < fe; a++) {
			if (*a != '@')
				continue;
			for (q = a + 1; q < fe && *q != ' ' && *q != '(' && *q != ',' && *q != ')' && *q != ';' && *q != ':' && *q != '\n'; q++)
				;
			if (q > a + 1 && xprivate(a + 1, q - a - 1, tls, ntls))
				ok = 0;
			a = q - 1;
		}
		if (!ok)
			continue;
		fputs("avail ", ko);
		for (p = s; p < fe; p = le) {
			char *t = p;
			le = lineend(p, fe);
			while (t < le && (*t == ' ' || *t == '\t'))
				t++;
			if (haspfx(t, le, "loc "))
				continue;
			fwrite(p, 1, le - p, ko);
		}
		if (fe[-1] != '\n')
			fputc('\n', ko);
	}
	fclose(ko);
	/* the avail bodies and types the kept ones name, transitively (a body
	 * this module took in from an import went into its own callers here:
	 * an importer of this module gets it too, and inlines it into the
	 * body it takes from here) */
	acarry(kb, kn);
	for (k = 0; k < natxt; k++)
		if (atxt[k].out == 1 && !atxt[k].isfn) {
			fputs(atxt[k].text, o);
			fputc('\n', o);
		}
	for (k = 0; k < natxt; k++)
		if (atxt[k].out == 1 && atxt[k].isfn)
			fputs(atxt[k].text, o);
	fwrite(kb, 1, kn, o);
	free(kb);
	for (k = 0; k < natxt; k++)
		atxt[k].out = 0;
	for (k = 0; k < ntls; k++)
		free(tls[k]);
	free(tls);
	if (fclose(o))
		die("cannot write '%s'", path);
}

/* the file's non-exported functions (header `func ...`, `noinline func`
 * aside) and the references to each: every @name in the text but its own
 * header */
static void
priv_count(uint nfn)
{
	uint k, h;
	char *a, *q, *e;

	for (k = 0; k < npriv; k++)
		free(priv[k].name);
	free(priv);
	priv = 0;
	npriv = 0;
	if (gflag || skip("inline") || skip("dropinl"))
		return;
	for (k = 0; k < nfn; k++)
		if (haspfx(xfn[k].s, xfn[k].e, "func ")) {
			priv = realloc(priv, (npriv + 1) * sizeof *priv);
			if (!priv)
				die("out of memory");
			priv[npriv].name = emalloc(xfn[k].nname + 1);
			memcpy(priv[npriv].name, xfn[k].name, xfn[k].nname);
			priv[npriv].name[xfn[k].nname] = 0;
			priv[npriv].len = xfn[k].nname;
			priv[npriv].s = xfn[k].s;
			priv[npriv].e = xfn[k].e;
			priv[npriv].refs = -1; /* its header */
			priv[npriv].deferred = 0;
			npriv++;
		}
	if (!npriv)
		return;
	free(privhead);
	nprivhead = 1;
	while (nprivhead < 2 * npriv)
		nprivhead *= 2;
	privhead = emalloc(nprivhead * sizeof *privhead);
	for (k = 0; k < nprivhead; k++)
		privhead[k] = -1u;
	for (k = 0; k < npriv; k++) {
		h = rhash(priv[k].name, priv[k].len) & (nprivhead - 1);
		priv[k].next = privhead[h];
		privhead[h] = k;
	}
	e = xbuf + xlen;
	for (a = xbuf; a < e; a++) {
		if (*a != '@')
			continue;
		for (q = a + 1; q < e && *q != ' ' && *q != '(' && *q != ',' && *q != ')' && *q != ';' && *q != ':' && *q != '\n' && *q != '}' && *q != ']'; q++)
			;
		Priv *pv = priv_find(a + 1, q - a - 1);
		if (pv)
			pv->refs++;
		a = q - 1;
	}
}

/* an inlined copy replaced a call of name */
void
inl_unref(char *name)
{
	Priv *pv = priv_find(name, strlen(name));

	if (pv)
		pv->refs--;
}

/* fn was just kept for inlining: when it is one of the file's
 * non-exported functions, it is emitted at the end of the file, if still
 * referenced (1: do not emit it now) */
int
inl_defer(Fn *fn)
{
	Priv *pv;
	uint32_t id;

	if (!inl_eligible(fn))
		return 0;
	id = intern(fn->name);
	if (id >= nbyid || !byid[id] || strcmp(byid[id]->name, fn->name) != 0
	|| byid[id]->evalonly)
		return 0;
	pv = priv_find(fn->name, strlen(fn->name));
	if (!pv)
		return 0;
	pv->deferred = 1;
	return 1;
}

/* the end of a file: its deferred functions still referenced, parsed again
 * (after the file's types, consts and source files) and emitted */
void
inl_flush(SigilUnit *unit, char *f, Sink *sink)
{
	char *b = 0, *p, *le, *e;
	size_t n = 0;
	FILE *o;
	uint k, nout = 0;

	for (k = 0; k < npriv; k++)
		if (priv[k].deferred && priv[k].refs > 0)
			nout++;
	if (getenv("SIGIL_INLDBG"))
		for (k = 0; k < npriv; k++)
			if (priv[k].deferred)
				fprintf(stderr, "inl %s %s (refs %d)\n", priv[k].refs > 0 ? "emit" : "drop", priv[k].name, priv[k].refs);
	if (!nout)
		goto out;
	o = open_memstream(&b, &n);
	if (!o)
		die("out of memory");
	e = xbuf + xlen;
	for (p = xbuf; p < e; p = le) {
		le = lineend(p, e);
		if (haspfx(p, le, "type ") || haspfx(p, le, "const ") || haspfx(p, le, "file "))
			fwrite(p, 1, le - p, o);
	}
	for (k = 0; k < npriv; k++)
		if (priv[k].deferred && priv[k].refs > 0)
			fwrite(priv[k].s, 1, priv[k].e - priv[k].s, o);
	fclose(o);
	free(lmap);
	lmap = 0;
	nlmap = 0;
	o = fmemopen(b, n, "r");
	if (!o)
		die("fmemopen failed");
	parse_sigil(unit, o, f, sink, PM_Replay);
	fclose(o);
	free(b);
out:
	for (k = 0; k < npriv; k++)
		priv[k].deferred = 0;
}
