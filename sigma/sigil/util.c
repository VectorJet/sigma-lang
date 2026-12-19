#include "all.h"
#include "srcpos/srcpos.h"
#include "sigil.h"
#include <stdarg.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>

char *sigil_input;
char *sigil_curfn;
int sigil_curfn_line;
char *sigil_cmdline;

typedef struct Bitset Bitset;
typedef struct Vec Vec;
typedef struct Bucket Bucket;

struct Vec {
	ulong mag;
	Pool pool;
	size_t esz;
	ulong cap;
	union {
		long long ll;
		long double ld;
		void *ptr;
	} align[];
};

struct Bucket {
	uint nstr;
	char **str;
};

enum {
	VMin = 2,
	VMag = 0xcabba9e,
	NPtr = 256,
	IBits = 12,
	IMask = (1<<IBits) - 1,
};

Typ *typ;
uint ntyp;
Ins insb[NIns], *curi;


static Bucket itbl[IMask+1]; /* string interning table */

uint32_t
hash(char *s)
{
	uint32_t h;

	for (h=0; *s; ++s)
		h = *s + 17*h;
	return h;
}

/* the note a backend report carries: the function it was compiling */
static void
fn_note(void)
{
	static char nb[256];

	if (sigil_curfn) {
		snprintf(nb, sizeof nb, "in function '%s' (sigIL line %d)", sigil_curfn, sigil_curfn_line);
		zork_note(nb);
	}
}

/* keep a copy of the input an internal error came from: sigc may remove its
 * temporary sigIL, and the repro must still run. 0 when it cannot. */
static char *
keep_input(void)
{
	static char kept[512];
	const char *dir = getenv("TMPDIR");
	FILE *in, *out;
	char buf[8192];
	size_t n;

	if (!sigil_input || !(in = fopen(sigil_input, "rb")))
		return 0;
	snprintf(kept, sizeof kept, "%s/sigil-repro-%d.sigil", dir && *dir ? dir : "/tmp", (int)getpid());
	if (!(out = fopen(kept, "wb"))) {
		fclose(in);
		return 0;
	}
	while ((n = fread(buf, 1, sizeof buf, in)) > 0)
		fwrite(buf, 1, n, out);
	fclose(in);
	fclose(out);
	return kept;
}

/* where a report points: the Sigma statement when the sigIL carries `loc`
 * (29.3.1), and then the sigIL position as a note. While a body is parsed
 * that is the statement being read; later passes only know the function,
 * so they point at its first statement. */
void
srcpos_where(char **path, int *line, int *col)
{
	static char nb[640];
	int which = sigil_parsing ? 0 : 1;
	char *sp = (char *)(intptr_t)srcpos_path(which);

	if (!sp)
		return;
	if (*line > 0 && *col > 0)
		snprintf(nb, sizeof nb, "in the sigIL: %s:%d:%d", *path ? *path : "<input>", *line, *col);
	else if (*line > 0)
		snprintf(nb, sizeof nb, "in the sigIL: %s:%d", *path ? *path : "<input>", *line);
	else
		snprintf(nb, sizeof nb, "in the sigIL: %s", *path ? *path : "<input>");
	zork_note(nb);
	*path = sp;
	*line = (int)srcpos_line(which);
	*col = (int)srcpos_col(which);
}

/* an internal error (a broken invariant, not a user mistake): E035 through
 * Zork, with the function, the source file of the check, and a command that
 * reproduces it on a kept copy of the input (Z10) */
void
die_(char *file, char *s, ...)
{
	va_list ap;
	static char rb[1024];
	static char wb[256];
	char *kept;

	snprintf(wb, sizeof wb, "sigil's check in %s failed: this is a bug in sigil, not in your program.", file);
	zork_why(wb);
	kept = keep_input();
	if (kept && sigil_cmdline) {
		/* the command with the kept copy in place of the input */
		static char cmd[768];
		char *at = sigil_input ? strstr(sigil_cmdline, sigil_input) : 0;
		if (at)
			snprintf(cmd, sizeof cmd, "%.*s%s%s", (int)(at - sigil_cmdline), sigil_cmdline, kept, at + strlen(sigil_input));
		else
			snprintf(cmd, sizeof cmd, "%s", sigil_cmdline);
		snprintf(rb, sizeof rb, "Report it with %s; this reproduces it: %s", kept, cmd);
		zork_fix(rb);
	} else if (sigil_cmdline) {
		snprintf(rb, sizeof rb, "Report it with the command: %s", sigil_cmdline);
		zork_fix(rb);
	}
	fn_note();
	{
		char *wp = sigil_input;
		int wl = sigil_curfn ? sigil_curfn_line : 0, wc = 0;
		srcpos_where(&wp, &wl, &wc);
		va_start(ap, s);
		zork_vreport(ZORK_CODEGEN, "E035", wp, wl, wc, s, ap);
	}
	va_end(ap);
	abort();
}

void
codeerr(int code, char *s, ...)
{
	va_list ap;

	/* sigIL backend diagnostics carry the book's C0xx error codes
	 * (Chapter 30.15), reported through Zork like the rest of the toolchain */
	char cbuf[8];
	snprintf(cbuf, sizeof cbuf, "C%03d", code);
	fn_note();
	{
		char *wp = sigil_input;
		int wl = sigil_curfn ? sigil_curfn_line : 0, wc = 0;
		srcpos_where(&wp, &wl, &wc);
		va_start(ap, s);
		zork_vreport(ZORK_CODEGEN, cbuf, wp, wl, wc, s, ap);
	}
	va_end(ap);
	exit(1);
}

void
verr(int code, char *s, ...)
{
	va_list ap;

	/* SSA verifier diagnostics carry the book's S0xx codes
	 * (Appendix A.3.1), reported through Zork */
	char cbuf[8];
	snprintf(cbuf, sizeof cbuf, "S%03d", code);
	fn_note();
	{
		char *wp = sigil_input;
		int wl = sigil_curfn ? sigil_curfn_line : 0, wc = 0;
		srcpos_where(&wp, &wl, &wc);
		va_start(ap, s);
		zork_vreport(ZORK_CODEGEN, cbuf, wp, wl, wc, s, ap);
	}
	va_end(ap);
	exit(1);
}

void *
emalloc(size_t n)
{
	void *p;

	p = calloc(1, n);
	if (!p)
		die("emalloc, out of memory");
	return p;
}

/* The function arena: freeall() drops everything at the end of each data
 * definition and function. A bump allocator over 1 MiB chunks, reused
 * from one function to the next; requests over a quarter chunk get their
 * own block. Memory comes back zeroed, as calloc's did: a chunk is cleared
 * (up to what was used) when freeall() returns it to the spares. */
typedef struct Chunk Chunk;
struct Chunk {
	Chunk *next;
	size_t used, cap;
	size_t pad;  /* keeps the data 16-byte aligned */
};

enum { ChunkSz = 1 << 20 };

static Chunk *chunks; /* in use, the current one first */
static Chunk *spares; /* cleared, ready */
static void **bigs;   /* own blocks: each starts with the next one's address */

void *
alloc(size_t n)
{
	Chunk *c;
	void **b;
	char *p;

	if (n == 0)
		return 0;
	n = (n + 15) & ~(size_t)15;
	if (n > ChunkSz / 4) {
		b = emalloc(n + 16);
		b[0] = bigs;
		bigs = b;
		return (char *)b + 16;
	}
	c = chunks;
	if (!c || c->used + n > c->cap) {
		if (spares) {
			c = spares;
			spares = c->next;
		} else {
			c = emalloc(sizeof *c + ChunkSz);
			c->cap = ChunkSz;
		}
		c->used = 0;
		c->next = chunks;
		chunks = c;
	}
	p = (char *)(c + 1) + c->used;
	c->used += n;
	return p;
}

void
freeall()
{
	Chunk *c;
	void **b;

	while ((c = chunks)) {
		chunks = c->next;
		memset(c + 1, 0, c->used);
		c->used = 0;
		c->next = spares;
		spares = c;
	}
	while ((b = bigs)) {
		bigs = b[0];
		free(b);
	}
}

void *
vnew(ulong len, size_t esz, Pool pool)
{
	void *(*f)(size_t);
	ulong cap;
	Vec *v;

	for (cap=VMin; cap<len; cap*=2)
		;
	f = pool == PHeap ? emalloc : alloc;
	v = f(cap * esz + sizeof(Vec));
	v->mag = VMag;
	v->cap = cap;
	v->esz = esz;
	v->pool = pool;
	return v + 1;
}

void
vfree(void *p)
{
	Vec *v;

	v = (Vec *)p - 1;
	assert(v->mag == VMag);
	if (v->pool == PHeap) {
		v->mag = 0;
		free(v);
	}
}

void
vgrow(void *vp, ulong len)
{
	Vec *v;
	void *v1;

	v = *(Vec **)vp - 1;
	assert(v+1 && v->mag == VMag);
	if (v->cap >= len)
		return;
	v1 = vnew(len, v->esz, v->pool);
	memcpy(v1, v+1, v->cap * v->esz);
	vfree(v+1);
	*(Vec **)vp = v1;
}

void
addins(Ins **pvins, uint *pnins, Ins *i)
{
	if (i->op == Onop)
		return;
	vgrow(pvins, ++(*pnins));
	(*pvins)[(*pnins)-1] = *i;
}

void
addbins(Ins **pvins, uint *pnins, Blk *b)
{
	Ins *i;

	for (i=b->ins; i<&b->ins[b->nins]; i++)
		addins(pvins, pnins, i);
}

char *
strf(Pool pool, char *s, ...)
{
	va_list ap;
	int n;
	char *p;

	va_start(ap, s);
	n = vsnprintf(NULL, 0, s, ap);
	va_end(ap);
	p = (pool == PFn ? alloc : emalloc)(n + 1);
	va_start(ap, s);
	vsnprintf(p, n + 1, s, ap);
	va_end(ap);
	return p;
}

uint32_t
intern(char *s)
{
	Bucket *b;
	uint32_t h;
	uint i, n;

	h = hash(s) & IMask;
	b = &itbl[h];
	n = b->nstr;

	for (i=0; i<n; i++)
		if (strcmp(s, b->str[i]) == 0)
			return h + (i<<IBits);

	if (n == 1<<(32-IBits))
		die("interning table overflow");
	if (n == 0)
		b->str = vnew(1, sizeof b->str[0], PHeap);
	else if ((n & (n-1)) == 0)
		vgrow(&b->str, n+n);

	b->str[n] = emalloc(strlen(s)+1);
	b->nstr = n + 1;
	strcpy(b->str[n], s);
	return h + (n<<IBits);
}

char *
str(uint32_t id)
{
	assert(id>>IBits < itbl[id&IMask].nstr);
	return itbl[id&IMask].str[id>>IBits];
}

int
isreg(Ref r)
{
	return rtype(r) == RTmp && r.val < Tmp0;
}

int
iscmp(int op, int *pk, int *pc)
{
	if (Ocmpw <= op && op <= Ocmpw1) {
		*pc = op - Ocmpw;
		*pk = Kw;
	}
	else if (Ocmpl <= op && op <= Ocmpl1) {
		*pc = op - Ocmpl;
		*pk = Kl;
	}
	else if (Ocmps <= op && op <= Ocmps1) {
		*pc = NCmpI + op - Ocmps;
		*pk = Ks;
	}
	else if (Ocmpd <= op && op <= Ocmpd1) {
		*pc = NCmpI + op - Ocmpd;
		*pk = Kd;
	}
	else
		return 0;
	return 1;
}

void
igroup(Blk *b, Ins *i, Ins **i0, Ins **i1)
{
	Ins *ib, *ie;

	ib = b->ins;
	ie = ib + b->nins;
	switch (i->op) {
	case Oblit0:
		*i0 = i;
		*i1 = i + 2;
		return;
	case Oblit1:
		*i0 = i - 1;
		*i1 = i + 1;
		return;
	case_Opar:
		for (; i>ib && ispar((i-1)->op); i--)
			;
		*i0 = i;
		for (; i<ie && ispar(i->op); i++)
			;
		*i1 = i;
		return;
	case Ocall:
	case_Oarg:
		for (; i>ib && isarg((i-1)->op); i--)
			;
		*i0 = i;
		for (; i<ie && i->op != Ocall; i++)
			;
		assert(i < ie);
		*i1 = i + 1;
		return;
	case Osyscall:
	case Osysarg:
		for (; i>ib && (i-1)->op == Osysarg; i--)
			;
		*i0 = i;
		for (; i<ie && i->op != Osyscall; i++)
			;
		assert(i < ie);
		*i1 = i + 1;
		return;
	case Osel1:
		for (; i>ib && (i-1)->op == Osel1; i--)
			;
		assert(i->op == Osel0);
		/* fall through */
	case Osel0:
		*i0 = i++;
		for (; i<ie && i->op == Osel1; i++)
			;
		*i1 = i;
		return;
	default:
		if (ispar(i->op))
			goto case_Opar;
		if (isarg(i->op))
			goto case_Oarg;
		*i0 = i;
		*i1 = i + 1;
		return;
	}
}

/* is operand n of i a pointer? The op table spells those "m", which is
 * class l, so on a 32-bit target they are the odd ones out. */
int
isaddrarg(Ins *i, int n)
{
	switch (i->op) {
	case Ovaarg:
	case Ovastart:
	case Ocall:
		return n == 0;
	case Oblit0:
		return 1;
	case Oargc:
		return n == 1;
	case Oarge:
		return n == 0;
	}
	return ((isload(i->op) || isvload(i->op)) && n == 0)
	    || ((isstore(i->op) || isvstore(i->op)) && n == 1);
}

int
argcls(Ins *i, int n)
{
	int k = optab[i->op].argcls[n][i->cls];

	/* pointer operands are class w on a 32-bit target */
	if (T.ptrsz == 4 && k == Kl && isaddrarg(i, n))
		return Kw;
	return k;
}

/* isel of a Jswitch terminator: the dispatch becomes the block's last
 * instruction, Oswitch, which reads a private copy of the index (it is
 * clobbered while the jump target is computed) and which the emitter
 * expands into the bounds check, the table and the indirect jump. The
 * targets stay on the block (s1 is the default, sw the table). */
void
selswitch(Blk *b, Fn *fn)
{
	Ref r, t;

	r = b->jmp.arg;
	b->jmp.arg = R;
	t = newtmp("sw", PCLS, fn);
	emit(Oswitch, PCLS, R, t, R);
	emit(Ocopy, PCLS, t, r, R);
}

void
emit(int op, int k, Ref to, Ref arg0, Ref arg1)
{
	if (curi == insb)
		die("emit, too many instructions");
	*--curi = (Ins){
		.op = op, .cls = k,
		.to = to, .arg = {arg0, arg1}
	};
}

void
emiti(Ins i)
{
	emit(i.op, i.cls, i.to, i.arg[0], i.arg[1]);
	curi->sigil_ty = i.sigil_ty;
	curi->sigil_arg_ty[0] = i.sigil_arg_ty[0];
	curi->sigil_arg_ty[1] = i.sigil_arg_ty[1];
	curi->contract = i.contract;
}

void
idup(Blk *b, Ins *s, ulong n)
{
	vgrow(&b->ins, n);
	icpy(b->ins, s, n);
	b->nins = n;
}

Ins *
icpy(Ins *d, Ins *s, ulong n)
{
	if (n)
		memmove(d, s, n * sizeof(Ins));
	return d + n;
}

static int cmptab[][2] ={
	             /* negation swap */
	[Ciule]      = {Ciugt,   Ciuge},
	[Ciult]      = {Ciuge,   Ciugt},
	[Ciugt]      = {Ciule,   Ciult},
	[Ciuge]      = {Ciult,   Ciule},
	[Cisle]      = {Cisgt,   Cisge},
	[Cislt]      = {Cisge,   Cisgt},
	[Cisgt]      = {Cisle,   Cislt},
	[Cisge]      = {Cislt,   Cisle},
	[Cieq]       = {Cine,    Cieq},
	[Cine]       = {Cieq,    Cine},
	[NCmpI+Cfle] = {-1,      NCmpI+Cfge},
	[NCmpI+Cflt] = {-1,      NCmpI+Cfgt},
	[NCmpI+Cfgt] = {-1,      NCmpI+Cflt},
	[NCmpI+Cfge] = {-1,      NCmpI+Cfle},
	[NCmpI+Cfeq] = {-1,      NCmpI+Cfeq},
	[NCmpI+Cfne] = {-1,      NCmpI+Cfne},
	[NCmpI+Cfo]  = {-1,      NCmpI+Cfo},
	[NCmpI+Cfuo] = {-1,      NCmpI+Cfuo},
};

int
cmpop(int c)
{
	assert(0 <= c && c < NCmp);
	return cmptab[c][1];
}

int
clsmerge(short *pk, short k)
{
	short k1;

	k1 = *pk;
	if (k1 == Kx) {
		*pk = k;
		return 0;
	}
	if ((k1 == Kw && k == Kl) || (k1 == Kl && k == Kw)) {
		*pk = Kw;
		return 0;
	}
	return k1 != k;
}

int
phicls(int t, Tmp *tmp)
{
	int t1;

	t1 = tmp[t].phi;
	if (!t1)
		return t;
	t1 = phicls(t1, tmp);
	tmp[t].phi = t1;
	return t1;
}

uint
phiargn(Phi *p, Blk *b)
{
	uint n;

	if (p)
		for (n=0; n<p->narg; n++)
			if (p->blk[n] == b)
				return n;
	return -1;
}

Ref
phiarg(Phi *p, Blk *b)
{
	uint n;

	n = phiargn(p, b);
	assert(n != -1u && "block not found");
	return p->arg[n];
}

Ref
newtmp(char *prfx, int k,  Fn *fn)
{
	static int n;
	int t;

	t = fn->ntmp++;
	vgrow(&fn->tmp, fn->ntmp);
	memset(&fn->tmp[t], 0, sizeof(Tmp));
	if (prfx) {
		/* "%s.%d" without printf: every temporary is named, and two
		 * vsnprintf calls a name were ~5% of a large module */
		char d[12], *p;
		size_t l;
		int i = 0, v = ++n;

		if (v < 0)
			fn->tmp[t].name = strf(PFn, "%s.%d", prfx, v);
		else {
			do
				d[i++] = '0' + v % 10;
			while ((v /= 10));
			l = strlen(prfx);
			p = alloc(l + 1 + i + 1);
			memcpy(p, prfx, l);
			p[l++] = '.';
			while (i)
				p[l++] = d[--i];
			p[l] = 0;
			fn->tmp[t].name = p;
		}
	}
	fn->tmp[t].cls = k;
	fn->tmp[t].slot = -1;
	fn->tmp[t].nuse = +1;
	fn->tmp[t].ndef = +1;
	return TMP(t);
}

/* The constant-size allocs of the entry block (fast allocs) get frame
 * slots, and each becomes a nop. Its size is rounded up to 4 << (al -
 * Oalloc) bytes, and sz is then in 4-byte slot words. hook, when set,
 * runs for each alloc after its slot is assigned and before it is
 * removed; it may add temporaries (newtmp may move fn->tmp). */
void
fastalloc_slots(Fn *fn, void (*hook)(Fn *, Ins *, int64_t))
{
	Blk *b = fn->start;
	Ins *i;
	int n, al;
	int64_t sz;

	/* specific to NAlign == 3 */
	for (al=Oalloc, n=4; al<=Oalloc1; al++, n*=2)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == al) {
				if (rtype(i->arg[0]) != RCon)
					continue;
				sz = fn->con[i->arg[0].val].bits.i;
				if (sz < 0 || sz >= INT_MAX-15)
					err("invalid alloc size %"PRId64, sz);
				sz = (sz + n-1) & -n;
				sz /= 4;
				if (sz > INT_MAX - fn->slot)
					die("alloc too large");
				fn->tmp[i->to.val].slot = fn->slot;
				fn->salign = 2 + al - Oalloc;
				if (hook)
					hook(fn, i, sz);
				fn->slot += sz;
				*i = (Ins){.op = Onop};
			}
}

void
chuse(Ref r, int du, Fn *fn)
{
	if (rtype(r) == RTmp)
		fn->tmp[r.val].nuse += du;
}

int
symeq(Sym s0, Sym s1)
{
	return s0.type == s1.type && s0.id == s1.id;
}

Ref
newcon(Con *c0, Fn *fn)
{
	Con *c1;
	int i;

	for (i=1; i<fn->ncon; i++) {
		c1 = &fn->con[i];
		if (c0->type == c1->type
		&& symeq(c0->sym, c1->sym)
		&& c0->bits.i == c1->bits.i)
			return CON(i);
	}
	vgrow(&fn->con, ++fn->ncon);
	fn->con[i] = *c0;
	return CON(i);
}

Ref
getcon(int64_t val, Fn *fn)
{
	int c;

	for (c=1; c<fn->ncon; c++)
		if (fn->con[c].type == CBits
		&& fn->con[c].bits.i == val)
			return CON(c);
	vgrow(&fn->con, ++fn->ncon);
	fn->con[c] = (Con){.type = CBits, .bits.i = val};
	return CON(c);
}

int
addcon(Con *c0, Con *c1, int m)
{
	if (m != 1 && c1->type == CAddr)
		return 0;
	if (c0->type == CUndef) {
		*c0 = *c1;
		c0->bits.i *= m;
	} else {
		if (c1->type == CAddr) {
			if (c0->type == CAddr)
				return 0;
			c0->type = CAddr;
			c0->sym = c1->sym;
		}
		c0->bits.i += c1->bits.i * m;
	}
	return 1;
}

int
isconbits(Fn *fn, Ref r, int64_t *v)
{
	Con *c;

	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		if (c->type == CBits) {
			*v = c->bits.i;
			return 1;
		}
	}
	return 0;
}

void
salloc(Ref rt, Ref rs, Fn *fn)
{
	Ref r0, r1;
	int64_t sz;

	/* we need to make sure
	 * the stack remains aligned
	 * (rsp = 0) mod 16
	 */
	fn->dynalloc = 1;
	if (rtype(rs) == RCon) {
		sz = fn->con[rs.val].bits.i;
		if (sz < 0 || sz >= INT_MAX-15)
			err("invalid alloc size %"PRId64, sz);
		sz = (sz + 15)  & -16;
		emit(Osalloc, PCLS, rt, getcon(sz, fn), R);
	} else {
		/* r0 = (r + 15) & -16 */
		r0 = newtmp("isel", PCLS, fn);
		r1 = newtmp("isel", PCLS, fn);
		emit(Osalloc, PCLS, rt, r0, R);
		emit(Oand, PCLS, r0, r1, getcon(-16, fn));
		emit(Oadd, PCLS, r1, rs, getcon(15, fn));
		if (fn->tmp[rs.val].slot != -1)
			err("unlikely alloc argument %%%s for %%%s",
				fn->tmp[rs.val].name, fn->tmp[rt.val].name);
	}
}

void
bsinit(BSet *bs, uint n)
{
	n = (n + NBit-1) / NBit;
	bs->nt = n;
	bs->t = alloc(n * sizeof bs->t[0]);
}

MAKESURE(NBit_is_64, NBit == 64);
inline static uint
popcnt(bits b)
{
	return __builtin_popcountll(b);
}

inline static int
firstbit(bits b)
{
	return __builtin_ctzll(b);
}

uint
bscount(BSet *bs)
{
	uint i, n;

	n = 0;
	for (i=0; i<bs->nt; i++)
		n += popcnt(bs->t[i]);
	return n;
}

static inline uint
bsmax(BSet *bs)
{
	return bs->nt * NBit;
}

void
bsset(BSet *bs, uint elt)
{
	assert(elt < bsmax(bs));
	bs->t[elt/NBit] |= BIT(elt%NBit);
}

void
bsclr(BSet *bs, uint elt)
{
	assert(elt < bsmax(bs));
	bs->t[elt/NBit] &= ~BIT(elt%NBit);
}

#define BSOP(f, op)                           \
	void                                  \
	f(BSet *a, BSet *b)                   \
	{                                     \
		uint i;                       \
		                              \
		assert(a->nt == b->nt);       \
		for (i=0; i<a->nt; i++)       \
			a->t[i] op b->t[i];   \
	}

BSOP(bscopy, =)
BSOP(bsunion, |=)
BSOP(bsinter, &=)
BSOP(bsdiff, &= ~)

int
bsequal(BSet *a, BSet *b)
{
	uint i;

	assert(a->nt == b->nt);
	for (i=0; i<a->nt; i++)
		if (a->t[i] != b->t[i])
			return 0;
	return 1;
}

void
bszero(BSet *bs)
{
	memset(bs->t, 0, bs->nt * sizeof bs->t[0]);
}

/* iterates on a bitset, use as follows
 *
 * 	for (i=0; bsiter(set, &i); i++)
 * 		use(i);
 *
 */
int
bsiter(BSet *bs, int *elt)
{
	bits b;
	uint t, i;

	i = *elt;
	t = i/NBit;
	if (t >= bs->nt)
		return 0;
	b = bs->t[t];
	b &= ~(BIT(i%NBit) - 1);
	while (!b) {
		++t;
		if (t >= bs->nt)
			return 0;
		b = bs->t[t];
	}
	*elt = NBit*t + firstbit(b);
	return 1;
}

void
dumpts(BSet *bs, Tmp *tmp, FILE *f)
{
	int t;

	fprintf(f, "[");
	for (t=Tmp0; bsiter(bs, &t); t++)
		fprintf(f, " %s", tmp[t].name);
	fprintf(f, " ]\n");
}

void
runmatch(uchar *code, Num *tn, Ref ref, Ref *var)
{
	Ref stkbuf[20], *stk;
	uchar *s, *pc;
	int bc, i;
	int n, nl, nr;

	assert(rtype(ref) == RTmp);
	stk = stkbuf;
	pc = code;
	while ((bc = *pc))
		switch (bc) {
		case 1: /* pushsym */
		case 2: /* push */
			assert(stk < &stkbuf[20]);
			assert(rtype(ref) == RTmp);
			nl = tn[ref.val].nl;
			nr = tn[ref.val].nr;
			if (bc == 1 && nl > nr) {
				*stk++ = tn[ref.val].l;
				ref = tn[ref.val].r;
			} else {
				*stk++ = tn[ref.val].r;
				ref = tn[ref.val].l;
			}
			pc++;
			break;
		case 3: /* set */
			var[*++pc] = ref;
			if (*(pc + 1) == 0)
				return;
			/* fall through */
		case 4: /* pop */
			assert(stk > &stkbuf[0]);
			ref = *--stk;
			pc++;
			break;
		case 5: /* switch */
			assert(rtype(ref) == RTmp);
			n = tn[ref.val].n;
			s = pc + 1;
			for (i=*s++; i>0; i--, s++)
				if (n == *s++)
					break;
			pc += *s;
			break;
		default: /* jump */
			assert(bc >= 10);
			pc = code + (bc - 10);
			break;
		}
}
