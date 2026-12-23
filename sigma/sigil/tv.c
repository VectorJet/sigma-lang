#include "all.h"
#include "tv.h"

/* Translation validation of the mid-end passes (SIGIL_VALIDATE=1).
 *
 * tv_begin keeps a copy of the function before a pass; tv_end runs the
 * copy and the pass's result on the same inputs with a small evaluator
 * and compares what each run does that a caller can see: the value it
 * returns, its calls (callee, arguments, the memory it has written so
 * far), its volatile accesses, and where it stops. A pass whose result
 * differs on some input is rejected and the function gets back its copy.
 *
 * This is differential testing at compile time, not proof: it finds the
 * wrong rewrites the inputs reach. Runs the evaluator cannot follow
 * (SIMD, va_arg, too many steps) and runs where the original has no
 * defined result (an undefined value decides a branch, a division by
 * zero) give no verdict. The evaluator is tveval.c.
 *
 *   SIGIL_VALIDATE=1        check every pass of the -O2 mid-end
 *   SIGIL_TV_LOG=1          one line per checked pass on stderr
 *   SIGIL_TV_SMT=<dir>      SMT-LIB obligations of accepted results (tvsmt.c)
 *   SIGIL_TV_ONLY=<passes>  check only those passes
 *   SIGIL_TV_FORCE=<pass>   reject every result of <pass> (tests the rollback)
 *   SIGIL_TV_INJECT=<pass>  after <pass>, break the result on purpose
 *                           (a vector add, or else an add, becomes a sub): it must be caught
 */

enum { VOk, VNone, VBad };

static int tv_on = -1, tv_log;
static char *tv_inject;
static uint tv_nchecked, tv_nrejected, tv_nnone;

int
tv_enabled(void)
{
	char *s;

	if (tv_on < 0) {
		s = getenv("SIGIL_VALIDATE");
		tv_on = s && *s && strcmp(s, "0") != 0;
		s = getenv("SIGIL_TV_LOG");
		tv_log = s && *s ? atoi(s) : 0;
		tv_inject = getenv("SIGIL_TV_INJECT");
		if (tv_on)
			atexit(tv_report);
	}
	return tv_on;
}


typedef struct BMap BMap;
struct BMap {
	Blk **k, **v;
	uint n;
};

static Blk *
bmap(BMap *m, Blk *b)
{
	uint h;

	if (!b)
		return 0;
	for (h = (uint)((uintptr_t)b >> 4) * 2654435761u & (m->n-1);; h = (h+1) & (m->n-1)) {
		if (m->k[h] == b)
			return m->v[h];
		if (!m->k[h])
			return 0;  /* a block no longer in the function */
	}
}

static void
bput(BMap *m, Blk *b, Blk *c)
{
	uint h;

	for (h = (uint)((uintptr_t)b >> 4) * 2654435761u & (m->n-1); m->k[h]; h = (h+1) & (m->n-1))
		;
	m->k[h] = b;
	m->v[h] = c;
}

/* a copy of f that shares nothing f's passes edit; the analyses (rpo,
 * preds, dominators, uses) are left for the caller to fill again */
static Fn *
fncopy(Fn *f)
{
	Fn *g;
	Blk *b, *c, **pc;
	Phi *p, *q, **pq;
	BMap m;
	uint n, k;
	int t;

	g = alloc(sizeof *g);
	*g = *f;
	for (n = 0, b = f->start; b; b = b->link)
		n++;
	for (m.n = 16; m.n < 2*n; m.n *= 2)
		;
	m.k = alloc(m.n * sizeof m.k[0]);
	m.v = alloc(m.n * sizeof m.v[0]);
	pc = &g->start;
	for (b = f->start; b; b = b->link) {
		c = newblk();
		*c = *b;
		c->ins = vnew(b->nins, sizeof(Ins), PFn);
		if (b->nins)
			memcpy(c->ins, b->ins, b->nins * sizeof(Ins));
		c->pred = vnew(0, sizeof c->pred[0], PFn);
		c->npred = 0;
		c->idom = c->dom = c->dlink = 0;
		c->fron = 0;
		c->nfron = 0;
		c->link = 0;
		/* liveness sets are reused by filllive: not shared */
		c->in->t = c->out->t = c->gen->t = 0;
		bput(&m, b, c);
		*pc = c;
		pc = &c->link;
	}
	for (b = f->start; b; b = b->link) {
		c = bmap(&m, b);
		c->s1 = bmap(&m, b->s1);
		c->s2 = bmap(&m, b->s2);
		if (b->sw) {
			c->sw = alloc((b->nsw ? b->nsw : 1) * sizeof(Blk *));
			for (k = 0; k < b->nsw; k++)
				c->sw[k] = bmap(&m, b->sw[k]);
		}
		pq = &c->phi;
		for (p = b->phi; p; p = p->link) {
			q = alloc(sizeof *q);
			*q = *p;
			q->arg = vnew(p->narg, sizeof(Ref), PFn);
			q->blk = vnew(p->narg, sizeof(Blk *), PFn);
			for (k = 0; k < p->narg; k++) {
				q->arg[k] = p->arg[k];
				q->blk[k] = bmap(&m, p->blk[k]);
			}
			q->link = 0;
			*pq = q;
			pq = &q->link;
		}
	}
	g->tmp = vnew(f->ntmp, sizeof(Tmp), PFn);
	memcpy(g->tmp, f->tmp, f->ntmp * sizeof(Tmp));
	for (t = 0; t < f->ntmp; t++) {
		g->tmp[t].use = vnew(0, sizeof(Use), PFn);
		g->tmp[t].nuse = 0;
		g->tmp[t].def = 0;
	}
	g->con = vnew(f->ncon, sizeof(Con), PFn);
	memcpy(g->con, f->con, f->ncon * sizeof(Con));
	if (f->mem) {
		g->mem = vnew(f->nmem, sizeof(Mem), PFn);
		if (f->nmem)
			memcpy(g->mem, f->mem, f->nmem * sizeof(Mem));
	}
	g->rpo = vnew(0, sizeof(Blk *), PFn);
	g->nblk = 0;
	return g;
}

/* f becomes (a copy of) s, with its analyses filled again (isssa: 1 in
 * SSA, 0 before it or after isel, -1 after register allocation) */
static void
fnrestore(Fn *f, Fn *s, int isssa)
{
	Fn *cf;
	Blk *b;
	Con *c;

	cf = fncopy(s);
	f->start = cf->start;
	f->tmp = cf->tmp;
	f->ntmp = cf->ntmp;
	f->con = cf->con;
	f->ncon = cf->ncon;
	f->mem = cf->mem;
	f->nmem = cf->nmem;
	f->rpo = cf->rpo;
	f->nblk = 0;
	/* gvn also folds a jnz on a constant, which isel then relies on: a
	 * function given back from before gvn gets that much of it */
	if (isssa)
		for (b = f->start; b; b = b->link)
			if (b->jmp.type == Jjnz && rtype(b->jmp.arg) == RCon) {
				c = &f->con[b->jmp.arg.val];
				if (c->type == CBits && !(uint32_t)c->bits.i)
					b->s1 = b->s2;
				b->jmp.type = Jjmp;
				b->jmp.arg = R;
				b->s2 = 0;
			}
	fillcfg(f);
	if (isssa < 0)  /* after register allocation: the cfg only */
		return;
	filluse(f);
	if (!isssa)
		return;
	fillalias(f);
	filluse(f);
	filldom(f);
}


static int
npars(Fn *fn)
{
	Ins *i;
	int n;

	n = 0;
	for (i = fn->start->ins; i < &fn->start->ins[fn->start->nins]; i++)
		n += ispar(i->op);
	return n;
}

/* does what the original does depend on where its slots are (the difference
 * of a slot's address and a pointer a call returned)? A pass moves slots,
 * so such a run says nothing */
static int
bylayout(Fn *fn, uint64_t *in, Out *o0, uint maxstep, int zcalls)
{
	Out o;

	tv_run(fn, in, &o, 0, maxstep, zcalls, 4080);
	return o.none || o.h != o0->h || o.nev != o0->nev;
}

static int
check(Fn *before, Fn *after, char **why, int *runbad)
{
	Out o0, o1;
	uint64_t in[NArg];
	int r, nok, nrun;
	uint maxstep;

	nok = 0;
	*why = "no run had a verdict";
	/* no parameters: the runs differ only in what calls return */
	nrun = npars(before) ? NRun : 2;
	maxstep = nrun == 2 ? NStep * 8 : NStep;
	for (r = 0; r < nrun; r++) {
		tv_inputs(before, r, in);
		tv_run(before, in, &o0, 0, maxstep, r & 1, 0);
		/* a long function: a few runs only */
		if (o0.steps > 10000 && nrun > r + 4)
			nrun = r + 4;
		if (o0.none || o0.trap) {
			if (o0.none)
				*why = o0.why;
			continue;
		}
		tv_run(after, in, &o1, &o0, maxstep, r & 1, 0);
		if (o1.none) {
			*why = o1.why;
			if (!o1.fault)  /* the evaluator's own limit */
				continue;
			*runbad = r;
			return VBad;
		}
		if (o0.h != o1.h || o0.nev != o1.nev || o1.trap) {
			if (bylayout(before, in, &o0, maxstep, r & 1)) {
				*why = "depends on where the slots are";
				continue;
			}
			*why = o1.trap ? "traps" : "trace differs";
			*runbad = r;
			return VBad;
		}
		nok++;
	}
	return nok ? VOk : VNone;
}

/* break the result on purpose: the first vector add becomes a sub, or
 * else the first add */
static int
inject(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b = fn->start; b; b = b->link)
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (Oqaddb <= i->op && i->op <= Oqaddl) {
				i->op += Oqsubb - Oqaddb;
				return 1;
			}
	for (b = fn->start; b; b = b->link)
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (i->op == Oadd && KBASE(i->cls) == 0
			&& rtype(i->to) == RTmp) {
				i->op = Osub;
				return 1;
			}
	return 0;
}

Fn *
tv_begin(Fn *fn)
{
	if (!tv_enabled())
		return 0;
	return fncopy(fn);
}

/* after the pass (and the analyses its caller fills after it): 1 if the
 * result was rejected and fn is back to its copy */
enum { MPlain, MInline, MNoSSA };

/* the pass left the function as it was (same blocks, same instructions) */
static int
unchanged(Fn *a, Fn *b)
{
	Blk *x, *y;
	uint k;

	for (x = a->start, y = b->start; x && y; x = x->link, y = y->link) {
		if (x->nins != y->nins || x->jmp.type != y->jmp.type)
			return 0;
		for (k = 0; k < x->nins; k++)
			if (x->ins[k].op != y->ins[k].op
			|| !req(x->ins[k].to, y->ins[k].to)
			|| !req(x->ins[k].arg[0], y->ins[k].arg[0])
			|| !req(x->ins[k].arg[1], y->ins[k].arg[1]))
				return 0;
	}
	return !x && !y;
}

/* SIGIL_TV_ONLY=<passes>: check those only */
static int
only(char *pass)
{
	char *s = getenv("SIGIL_TV_ONLY");

	return !s || inlist(s, pass);
}

static int
tv_end_mode(char *pass, Fn *fn, Fn *before, int mode)
{
	Fn *after;
	char *why;
	int v, r, inj;

	if (!before || !only(pass))
		return 0;
	inj = 0;
	if (tv_inject && inlist(tv_inject, pass))
		inj = inject(fn);
	after = fncopy(fn);
	r = -1;
	/* inline: a call of a kept body runs that body, in both */
	if (mode == MInline)
		tv_callee = inl_fn;
	v = check(before, after, &why, &r);
	tv_callee = 0;
	/* SIGIL_TV_FORCE=<pass>: every result is rejected (tests rollback) */
	if (getenv("SIGIL_TV_FORCE") && inlist(getenv("SIGIL_TV_FORCE"), pass)) {
		v = VBad;
		why = "forced";
	}
	/* SIGIL_TV_SMT: the obligation, for a solver (tvsmt.c) */
	if (v == VOk || (inj && v == VBad))
		tv_smt(pass, before, after, inj);
	tv_nchecked++;
	if (v == VNone)
		tv_nnone++;
	if (tv_log || v == VBad || inj)
		fprintf(stderr, "tv: %s: pass %s %s%s%s%s\n", fn->name, pass,
			v == VOk ? "ok" : v == VNone ? "no verdict: " : "rejected: ",
			v == VOk ? "" : why,
			inj ? (v == VBad ? " (injected a fault, caught)"
				: " (injected a fault, NOT caught)") : "",
			tv_log && unchanged(before, after) ? " (unchanged)" : "");
	if (v != VBad)
		return 0;
	tv_nrejected++;
	if (r >= 0 && tv_log)
		fprintf(stderr, "tv: %s: run %d\n", fn->name, r);
	if (tv_log > 1) {
		fprintf(stderr, "tv: before %s:\n", pass);
		printfn(before, stderr);
		fprintf(stderr, "tv: after %s:\n", pass);
		printfn(after, stderr);
	}
	/* not undone: inl_apply also counted the references it replaced,
	 * which decide what helpers are emitted, and every pass after ssa
	 * needs SSA form; */
	/* arm32 (32-bit pointers) cannot compile some functions without the
	 * folding of gvn, loadopt and coalesce (as with SIGIL_SKIP) */
	if (mode == MInline || !strcmp(pass, "ssa")
	|| (T.ptrsz == 4 && inlist("gvn,loadopt,coalesce", pass))) {
		fprintf(stderr, "tv: %s: %s result kept (it cannot be undone)\n",
			fn->name, pass);
		return 0;
	}
	fnrestore(fn, before, mode == MPlain);
	return 1;
}

int
tv_end(char *pass, Fn *fn, Fn *before)
{
	return tv_end_mode(pass, fn, before, MPlain);
}

/* inl_apply: calls of kept bodies are run, not hashed */
int
tv_end_inline(Fn *fn, Fn *before)
{
	return tv_end_mode("inline", fn, before, MInline);
}

/* break a remat result on purpose: the first constant copied at l is
 * copied at w (the class mistake remat once made) */
static int
inject_struct(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b = fn->start; b; b = b->link)
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (i->op == Ocopy && i->cls == Kl && rtype(i->arg[0]) == RCon
			&& fn->con[i->arg[0].val].type == CBits
			&& fn->con[i->arg[0].val].bits.i != (int32_t)fn->con[i->arg[0].val].bits.i) {
				i->cls = Kw;
				return 1;
			}
	return 0;
}

/* break a rotloops result on purpose: a rotated block's branch goes the
 * other way */
static int
inject_rot(Fn *fn)
{
	Blk *b, *t;

	for (b = fn->start; b; b = b->link)
		if ((b->jmp.type == Jjnz || INRANGE(b->jmp.type, Jjf, Jjf1))
		&& b->s1 != b->s2 && b->nins) {
			t = b->s1;
			b->s1 = b->s2;
			b->s2 = t;
			return 1;
		}
	return 0;
}

/* passes after instruction selection (remat, rotloops): the structural
 * checks of tvstruct.c, not runs; a rejected result is undone */
int
tv_end_struct(char *pass, Fn *fn, Fn *before)
{
	Fn *after;
	char *why;
	int inj, rot;

	if (!before || !only(pass))
		return 0;
	rot = !strcmp(pass, "rotloops");
	inj = tv_inject && inlist(tv_inject, pass)
		&& (rot ? inject_rot(fn) : inject_struct(fn));
	after = fncopy(fn);
	why = rot ? tv_struct_rot(before, after) : tv_struct(before, after);
	if (getenv("SIGIL_TV_FORCE") && inlist(getenv("SIGIL_TV_FORCE"), pass))
		why = "forced";
	tv_nchecked++;
	if (tv_log || why || inj)
		fprintf(stderr, "tv: %s: pass %s %s%s%s\n", fn->name, pass,
			why ? "rejected: " : "ok", why ? why : "",
			inj ? (why ? " (injected a fault, caught)"
				: " (injected a fault, NOT caught)") : "");
	if (!why)
		return 0;
	tv_nrejected++;
	fnrestore(fn, before, rot ? -1 : 0);
	return 1;
}

/* passes before SSA (sroa, promote, ssa itself) */
int
tv_end_nossa(char *pass, Fn *fn, Fn *before)
{
	return tv_end_mode(pass, fn, before, MNoSSA);
}

void
tv_report(void)
{
	if (tv_on > 0 && (tv_log || tv_nrejected))
		fprintf(stderr, "tv: %u pass results checked, %u rejected, %u without a verdict\n",
			tv_nchecked, tv_nrejected, tv_nnone);
}
