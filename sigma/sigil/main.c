#define _GNU_SOURCE
#include "all.h"
#include "sigil.h"
#include "dwarf.h"
#include "objelf.h"
#include "as/as.h"
#include "config.h"
#include <ctype.h>
#include <getopt.h>
#include <sys/wait.h>
#include <unistd.h>

Target T;
int fsections;
int picflag;
int smallimage;
int gflag;   /* -g: emit .file/.loc DWARF line info (29.6, D3) */
/* the name is an item of a comma-separated list */
int
inlist(char *list, char *name)
{
	char *p;
	size_t n = strlen(name);

	/* "" would match everywhere, and p += 0 never moves on */
	if (n == 0)
		return 0;
	for (p = list; (p = strstr(p, name)); p += n)
		if ((p == list || p[-1] == ',') && (p[n] == 0 || p[n] == ','))
			return 1;
	return 0;
}

/* dev: SIGIL_SKIP=gvn,gcm,... skips those -O2 passes (bisecting a miscompile);
 * SIGIL_SKIP_FN=f,g,... limits that to the functions named */
int
skip(char *pass)
{
	static char *list, *fns;
	static int init;

	if (!init) {
		list = getenv("SIGIL_SKIP");
		fns = getenv("SIGIL_SKIP_FN");
		init = 1;
	}
	if (!list)
		return 0;
	if (fns && (!sigil_curfn || !inlist(fns, sigil_curfn)))
		return 0;
	return inlist(list, pass);
}

/* The pipeline's passes, by name. skip() (SIGIL_SKIP) is checked here, once,
 * for every entry: run_pass calls the pass unless it is skipped, pass_on
 * only asks. The pipeline (compile_fn) keeps the order and the analysis
 * calls between the passes. A pass that returns a flag (linrec, loopvec)
 * returns 0 when it is skipped. */
enum PassId {
	PSRanges, PSCombine0, PSEgraph, PSGvn, PSGcm, PSLicm, PSRemtests, PSLinrec,
	PSIfconvert, PSCombine1, PSLoopvec, PSPhisimpl1, PSRemat, PSRotloops,
	PSN
};
static int ps_ranges(Fn *f) { ranges(f); return 0; }
static int ps_combine0(Fn *f) { combine(f, 0); return 0; }
static int ps_egraph(Fn *f) { egraph(f); return 0; }
static int ps_gvn(Fn *f) { gvn(f); return 0; }
static int ps_gcm(Fn *f) { gcm(f); return 0; }
static int ps_licm(Fn *f) { licm(f); return 0; }
static int ps_remtests(Fn *f) { remtests(f); return 0; }
static int ps_linrec(Fn *f) { return linrec(f); }
static int ps_ifconvert(Fn *f) { ifconvert(f); return 0; }
static int ps_combine1(Fn *f) { combine(f, 1); return 0; }
static int ps_loopvec(Fn *f) { return loopvec(f); }
static int ps_phisimpl1(Fn *f) { phisimpl(f, 1); return 0; }
static int ps_remat(Fn *f) { remat(f); return 0; }
static int ps_rotloops(Fn *f) { rotloops(f); return 0; }
static struct {
	char *name;
	int (*run)(Fn *);
} passes[PSN] = {
	[PSRanges] = {"ranges", ps_ranges},
	[PSCombine0] = {"combine0", ps_combine0},
	[PSEgraph] = {"egraph", ps_egraph},
	[PSGvn] = {"gvn", ps_gvn},
	[PSGcm] = {"gcm", ps_gcm},
	[PSLicm] = {"licm", ps_licm},
	[PSRemtests] = {"remtests", ps_remtests},
	[PSLinrec] = {"linrec", ps_linrec},
	[PSIfconvert] = {"ifconvert", ps_ifconvert},
	[PSCombine1] = {"combine1", ps_combine1},
	[PSLoopvec] = {"loopvec", ps_loopvec},
	[PSPhisimpl1] = {"phisimpl", ps_phisimpl1},
	[PSRemat] = {"remat", ps_remat},
	[PSRotloops] = {"rotloops", ps_rotloops},
};

/* the pass is not skipped (its body may still be a no-op: callers that
 * act on the body, as licm and ifconvert do, ask this and do the rest) */
static int
pass_on(enum PassId p)
{
	return !skip(passes[p].name);
}

/* runs the pass unless it is skipped; its flag, or 0 */
static int
run_pass(enum PassId p, Fn *fn)
{
	Fn *tv;
	int r;

	if (!pass_on(p))
		return 0;
	/* remat and rotloops (after isel, rotloops after rega): structural
	 * checks (tvstruct.c) */
	tv = tv_begin(fn);
	r = passes[p].run(fn);
	if (tv && (p == PSRemat || p == PSRotloops ? tv_end_struct(passes[p].name, fn, tv)
	: tv_end(passes[p].name, fn, tv)))
		r = 0;
	return r;
}

int optlevel = 2; /* -O0/-O1/-O2, default -O2 (book 29.12, ch. 26) */

/*
 * --avail filter. Every --avail body is parsed and brought to SSA before the
 * module's own text, and a module imports the bodies of everything below it
 * (the root: about 1 MB of them), while it calls few. So only the bodies it
 * can reach are handed to the parser: the closure, over the avail bodies'
 * own references, of the @names the module's text mentions. Types and the
 * rest are kept whole. An unreached body could never be inlined (inl_find
 * looks bodies up by the callee's name), so the output is the same.
 * SIGIL_SKIP=availfilter turns it off.
 */
typedef struct ANm ANm;
struct ANm { char *p; uint n; int head; ANm *next; };
typedef struct AChunk AChunk;
struct AChunk { char *s, *e; int next, keep; };

/* avail_filter's index: names to bodies, and the bodies still to scan */
typedef struct AvailIdx {
	ANm **anm;
	AChunk *ach;
	uint nach;
	int *awork;
	uint nawork;
} AvailIdx;

#define NANM (1u << 14)

static uint32_t
anm_hash(char *p, uint n)
{
	uint32_t h = 2166136261u;

	while (n--)
		h = (h ^ (uchar)*p++) * 16777619u;
	return h;
}

/* the name's entry, made (head -2: wanted, no body seen) when mk */
static ANm *
anm_get(AvailIdx *x, char *p, uint n, int mk)
{
	ANm **b, *a;

	if (!x->anm)
		x->anm = emalloc(NANM * sizeof *x->anm);
	b = &x->anm[anm_hash(p, n) & (NANM - 1)];
	for (a = *b; a; a = a->next)
		if (a->n == n && memcmp(a->p, p, n) == 0)
			return a;
	if (!mk)
		return 0;
	a = emalloc(sizeof *a);
	a->p = p;
	a->n = n;
	a->head = -1;
	a->next = *b;
	*b = a;
	return a;
}

static int
anm_ch(int c)
{
	return isalnum(c) || c == '_' || c == '.' || c == '$';
}

/* every @name in [p, e): wanted; a newly wanted one's bodies to the work list */
static void
anm_scan(AvailIdx *x, char *p, char *e)
{
	char *q;
	ANm *a;

	for (; p < e; p++) {
		if (*p != '@')
			continue;
		for (q = p + 1; q < e && anm_ch((uchar)*q); q++)
			;
		if (q > p + 1) {
			a = anm_get(x, p + 1, q - p - 1, 1);
			if (a->head != -2) {
				int k;
				for (k = a->head; k >= 0; k = x->ach[k].next)
					if (!x->ach[k].keep) {
						x->ach[k].keep = 1;
						x->awork = realloc(x->awork, (x->nawork + 1) * sizeof *x->awork);
						if (!x->awork)
							die("out of memory");
						x->awork[x->nawork++] = k;
					}
				a->head = -2;
			}
		}
		p = q - 1;
	}
}

static char *slurp_file(char *, size_t *);

/* a path, or a library package's bundle member "FILE#OFF:LEN[:ILEN]" (sigc
 * build lib's libN.iface; sigc's core/rt reads it the same way): LEN bytes
 * at OFF of FILE, when no file has that name */
static char *
slurp(char *path, size_t *len)
{
	static char *bpath, *bbuf;
	static size_t blen;
	char *b, *h, *q;
	unsigned long long off, n;

	b = slurp_file(path, len);
	if (b || !(h = strrchr(path, '#')))
		return b;
	off = strtoull(h + 1, &q, 10);
	if (q == h + 1 || *q != ':')
		return 0;
	n = strtoull(q + 1, &q, 10);
	if (*q != 0 && *q != ':')
		return 0;
	if (!bpath || strncmp(bpath, path, h - path) != 0 || bpath[h - path] != 0) {
		free(bpath);
		free(bbuf);
		bpath = emalloc(h - path + 1);
		memcpy(bpath, path, h - path);
		bpath[h - path] = 0;
		bbuf = slurp_file(bpath, &blen);
	}
	if (!bbuf || off + n > blen)
		return 0;
	b = emalloc(n + 1);
	memcpy(b, bbuf + off, n);
	b[n] = 0;
	*len = n;
	return b;
}

static char *
slurp_file(char *path, size_t *len)
{
	FILE *f = fopen(path, "rb");
	char *b;
	size_t n = 0, cap = 1 << 16, r;

	if (!f)
		return 0;
	b = emalloc(cap);
	while ((r = fread(b + n, 1, cap - n, f)) > 0) {
		n += r;
		if (n == cap) {
			cap *= 2;
			b = realloc(b, cap);
			if (!b)
				die("out of memory");
		}
	}
	fclose(f);
	*len = n;
	return b;
}

static int
hasword(char *p, char *e, char *w)
{
	size_t n = strlen(w);

	for (; p + n <= e; p++)
		if (memcmp(p, w, n) == 0)
			return 1;
	return 0;
}

static char *
lnend(char *p, char *e)
{
	char *q = memchr(p, '\n', e - p);
	return q ? q + 1 : e;
}

/* the avail files' texts, filtered (0: a file that is not there) */
static char **
avail_filter(char **avail, uint navail, char **mains, int nmains, size_t **lens)
{
	char **txt = emalloc(navail * sizeof *txt), **out = emalloc(navail * sizeof *out);
	size_t *len = emalloc(navail * sizeof *len);
	uint ai, k;
	int mi;
	AvailIdx x = {0};

	*lens = emalloc(navail * sizeof **lens);
	/* the bodies, by name */
	for (ai = 0; ai < navail; ai++) {
		char *p, *e, *le, *q, *nm;
		int cur = -1;

		txt[ai] = slurp(avail[ai], &len[ai]);
		if (!txt[ai])
			continue;
		e = txt[ai] + len[ai];
		for (p = txt[ai]; p < e; p = le) {
			le = lnend(p, e);
			if (le - p > 6 && memcmp(p, "avail ", 6) == 0) {
				if (cur >= 0)
					x.ach[cur].e = p;
				cur = -1;
				/* a function: its name is the @token that a '(' ends */
				nm = 0;
				for (q = p; q < le && *q != '{'; q++)
					if (*q == '@') {
						char *t = q + 1;
						while (t < le && anm_ch((uchar)*t))
							t++;
						if (t < le && *t == '(') {
							nm = q + 1;
							break;
						}
						q = t - 1;
					}
				if (nm && hasword(p, le, " func ")) {
					uint nl;
					ANm *a;
					for (nl = 0; nm + nl < le && anm_ch((uchar)nm[nl]); nl++)
						;
					a = anm_get(&x, nm, nl, 1);
					x.ach = realloc(x.ach, (x.nach + 1) * sizeof *x.ach);
					if (!x.ach)
						die("out of memory");
					cur = x.nach++;
					x.ach[cur].s = p;
					x.ach[cur].e = e;
					x.ach[cur].keep = 0;
					x.ach[cur].next = a->head; /* nothing is wanted yet: >= -1 */
					a->head = cur;
				}
			}
		}
		if (cur >= 0)
			x.ach[cur].e = e;
	}
	/* what the module mentions, and what that reaches */
	for (mi = 0; mi < nmains; mi++) {
		size_t n;
		char *b = slurp(mains[mi], &n);
		if (b)
			anm_scan(&x, b, b + n); /* kept: anm points into it */
	}
	while (x.nawork) {
		k = x.awork[--x.nawork];
		anm_scan(&x, x.ach[k].s, x.ach[k].e);
	}
	if (getenv("SIGIL_AVAILDBG")) {
		uint nk = 0;
		for (k = 0; k < x.nach; k++)
			if (x.ach[k].keep) {
				nk++;
				fprintf(stderr, "avail keep %.*s", (int)(lnend(x.ach[k].s, x.ach[k].e) - x.ach[k].s), x.ach[k].s);
			}
		fprintf(stderr, "avail kept %u of %u bodies\n", nk, x.nach);
	}
	/* each file: its lines outside bodies, and its kept bodies */
	for (ai = 0, k = 0; ai < navail; ai++) {
		char *p, *e, *le, *o;
		size_t on = 0;

		out[ai] = 0;
		if (!txt[ai])
			continue;
		o = emalloc(len[ai] + 2);
		e = txt[ai] + len[ai];
		for (p = txt[ai]; p < e; p = le) {
			le = lnend(p, e);
			if (k < x.nach && x.ach[k].s == p) {
				if (x.ach[k].keep) {
					memcpy(o + on, x.ach[k].s, x.ach[k].e - x.ach[k].s);
					on += x.ach[k].e - x.ach[k].s;
				}
				le = x.ach[k].e;
				k++;
				continue;
			}
			memcpy(o + on, p, le - p);
			on += le - p;
		}
		out[ai] = o;
		(*lens)[ai] = on;
	}
	return out;
}

char debug['Z'+1] = {
	['P'] = 0, /* parsing */
	['M'] = 0, /* memory optimization */
	['N'] = 0, /* ssa construction */
	['C'] = 0, /* copy elimination */
	['G'] = 0, /* gvn/gcm */
	['E'] = 0, /* e-graph */
	['K'] = 0, /* if-conversion */
	['A'] = 0, /* abi lowering */
	['I'] = 0, /* instruction selection */
	['L'] = 0, /* liveness */
	['S'] = 0, /* spilling */
	['R'] = 0, /* reg. allocation */
};

extern Target T_amd64_sysv;
extern Target T_amd64_apple;
extern Target T_arm64;
extern Target T_arm64_apple;
extern Target T_rv64;
extern Target T_arm32;

/* M9 / decision D2 (book 29.2): the Windows x86-64 backend is gated
 * off — winabi.c still builds, but amd64_win is not selectable, so
 * `-t amd64_win` reports "unknown target" (the book's "planned" row).
 * tools/test.sigs skips the amd64_win suite when the target is absent. */
static Target *tlist[] = {
	&T_amd64_sysv,
	&T_amd64_apple,
	&T_arm64,
	&T_arm64_apple,
	&T_rv64,
	&T_arm32,
	0
};

/* What the parser's callbacks (func, data, dbgfile) and the end of main
 * write to. main owns it; the parsers get it as their Sink. */
typedef struct Driver {
	Sink sink;          /* first: the callbacks' Sink * is the Driver * */
	FILE *outf;
	int dbg;            /* -d: dumps on stderr instead of output */
	int in_sigil;       /* current input is sigIL (not QBE IL) */
	/* Function symtab for panic backtraces (book 26.2): with -g the
	 * panic runtime resolves return addresses to names via
	 * __sigil_symtab. The symbols are always emitted (flag 0 without -g)
	 * so rt_*.sigil links uniformly whether or not the program was
	 * compiled with -g. */
	char **symfns;      /* function names, in emission order */
	size_t nsymfns, csymfns;
	/* -g (D3): the data definition being read, DStart to DEnd */
	char *cur_name;
	DwarfMember *dms;
	int ndms, cdms;
	int cur_size;
} Driver;

/* book 29.11 cross-compilation driver flags: --target <triple> maps GNU
 * triples onto the internal target names (the book's sigc invocation
 * `sigc main.sig --target aarch64-linux-gnu`); --assembler <path> turns
 * the driver into an assemble step (assembly is staged to a temp file and
 * the named assembler produces the -o object); --sysroot <path> is passed
 * to the assembler as --sysroot=<path> (target system root for linking). */
static struct {
	char *triple;
	char *name;
} triples[] = {
	{ "x86_64-linux-gnu",        "amd64_sysv" },
	{ "x86_64-unknown-linux-gnu","amd64_sysv" },
	{ "amd64-linux-gnu",         "amd64_sysv" },
	{ "aarch64-linux-gnu",       "arm64" },
	{ "aarch64-unknown-linux-gnu","arm64" },
	{ "riscv64-linux-gnu",       "rv64" },
	{ "riscv64-unknown-linux-gnu","rv64" },
	{ "arm-linux-gnueabi",       "arm32" },
	{ "arm-none-eabi",           "arm32" },
	{ "armv4t-none-eabi",        "arm32" },
	{ "x86_64-apple-darwin",     "amd64_apple" },
	{ "aarch64-apple-darwin",    "arm64_apple" },
	{ 0, 0 }
};

/* ── explicit 8KB buffered emission (book 29.6) ───────────────────────
 * The assembly stream is wrapped in a counting cookie FILE with an
 * explicit 8KB buffer, so the ~65K per-instruction write() syscalls of
 * a naive emitter collapse to ~18 per file. The counter lets the test
 * suite assert the claim, and the final stats comment records it. */
#define OUTBUF_SZ 8192

typedef struct OC {
	FILE *real;
	unsigned long long writes, bytes;
} OC;

/* ── --object as a stream (emit_as) ───────────────────────────────────
 * The emitter's text goes to the assembler a line at a time instead of
 * being captured whole and split afterwards; a backend may also hand it
 * statements it built itself (as_insn, as_raw) once emit_sync() has
 * delivered every line written before them. */
EmitStream *emit_as;

static ssize_t
as_stream_write(void *cookie, const char *buf, size_t n)
{
	const char *nl;
	size_t k, whole = n;

	EmitStream *es = cookie;

	nl = memrchr(buf, '\n', n);
	if (!nl) {
		k = 0;
	} else {
		k = (size_t)(nl - buf) + 1;
		if (es->ncarry) {
			/* finish the carried line, then the rest whole */
			const char *f = memchr(buf, '\n', n);
			size_t m = (size_t)(f - buf) + 1;
			if (es->ncarry + m > es->ccarry) {
				es->ccarry = (es->ncarry + m) * 2;
				es->carry = realloc(es->carry, es->ccarry);
				if (!es->carry)
					die("out of memory");
			}
			memcpy(es->carry + es->ncarry, buf, m);
			if (as_text(es->as, es->carry, es->ncarry + m))
				die("--object: assembly failed");
			es->ncarry = 0;
			buf += m;
			n -= m;
			k -= m;
		}
		if (k && as_text(es->as, buf, k))
			die("--object: assembly failed");
	}
	if (n > k) {
		if (es->ncarry + (n - k) > es->ccarry) {
			es->ccarry = (es->ncarry + n - k) * 2;
			es->carry = realloc(es->carry, es->ccarry);
			if (!es->carry)
				die("out of memory");
		}
		memcpy(es->carry + es->ncarry, buf + k, n - k);
		es->ncarry += n - k;
	}
	return (ssize_t)whole;
}

void
emit_sync(void)
{
	fflush(emit_as->f);
	if (emit_as->ncarry)
		die("--object: a statement handed over mid-line");
}

static ssize_t
oc_write(void *cookie, const char *buf, size_t n)
{
	OC *o = cookie;
	o->writes++;
	o->bytes += n;
	return fwrite(buf, 1, n, o->real);
}

/* outf through oc, which counts what reaches the real stream */
static void
bufout_init(Driver *dr, OC *oc)
{
	cookie_io_functions_t ops = {0, oc_write, 0, 0};

	oc->real = dr->outf;
	oc->writes = oc->bytes = 0;
	dr->outf = fopencookie(oc, "w", ops);
	if (!dr->outf)
		die("fopencookie failed");
	/* an explicit buffer: musl's setvbuf ignores the size when buf is
	 * NULL and keeps its small default */
	static char obuf[OUTBUF_SZ];
	setvbuf(dr->outf, obuf, _IOFBF, OUTBUF_SZ);
}
int start_tls;

/* -g (D3): accumulate one `data` definition into a structure_type DIE so
 * user-defined stores show up in .debug_info. Items are unnamed members. */
static void
data(Sink *sink, Dat *d)
{
	Driver *dr = (Driver *)sink;
	tv_data(d);  /* SIGIL_VALIDATE: what the evaluator reads there */
	datsize_note(d);
	if (d->type == DStart) {
		dr->cur_name = d->name;
		dr->ndms = 0;
		dr->cur_size = 0;
	}
	if (gflag && d->type != DStart && d->type != DEnd) {
		int sz = 1, tid = dw_base("i8", DW_ATE_signed, 1);
		switch (d->type) {
		case DH: sz = 2; tid = dw_base("i16", DW_ATE_signed, 2); break;
		case DW: sz = 4; tid = dw_base("i32", DW_ATE_signed, 4); break;
		case DL: sz = 8; tid = dw_base("i64", DW_ATE_signed, 8); break;
		case DO: sz = 16; tid = dw_base("i128", DW_ATE_signed, 16); break;
		default: break;
		}
		if (dr->ndms == dr->cdms) {
			dr->cdms = dr->cdms ? dr->cdms * 2 : 8;
			dr->dms = realloc(dr->dms, dr->cdms * sizeof dr->dms[0]);
		}
		dr->dms[dr->ndms].name = "";
		dr->dms[dr->ndms].ttype = tid;
		dr->dms[dr->ndms].off = dr->cur_size;
		dr->ndms++;
		dr->cur_size += sz;
	}
	if (dr->dbg)
		return;
	emitdat(d, dr->outf);
	if (d->type == DEnd) {
		if (gflag) {
			int tid;
			if (dr->ndms > 1)
				tid = dw_struct(dr->cur_name, dr->cur_size, dr->ndms, dr->dms);
			else if (dr->ndms == 1)
				tid = dr->dms[0].ttype;
			else
				tid = dw_base("i8", DW_ATE_signed, 1);
			dwarf_global(dr->cur_name, tid);
		}
		fputs("/* end data */\n\n", dr->outf);
		freeall();
	}
}

static void func_body(Sink *, Fn *);

/* sigil_curfn is fn's name, which freeall() frees: cleared after, so code
 * outside a function (skip() in main, SIGIL_SKIP_FN) never reads it */
static void
func(Sink *sink, Fn *fn)
{
	func_body(sink, fn);
	sigil_curfn = 0;
	sigil_curfn_line = 0;
}

static int
nslot(Fn *fn)
{
	Ins *i;
	int n;

	n = 0;
	for (i=fn->start->ins; i<&fn->start->ins[fn->start->nins]; i++)
		n += isalloc(i->op);
	return n;
}

/* The bodies inlined brought their slots (a V3 result, a T!E, an any):
 * split and promote those too, now that caller and callee see each other's */
static void
splitagain(Fn *fn)
{
	Fn *tv;
	int r, n, nt, any;

	any = 0;
	tv = tv_begin(fn);
	for (r = 0; r < 2 && (n = nslot(fn)); r++) {
		nt = fn->ntmp;
		addrcopy(fn);
		filluse(fn);
		if (sroa(fn))
			filluse(fn);
		promote(fn);
		filluse(fn);
		if (nslot(fn) == n && fn->ntmp == nt)
			break; /* no slot split or gone: still in ssa form */
		any = 1;
	}
	if (any) {
		ssa_again = 1;
		ssa(fn);
		ssa_again = 0;
		filluse(fn);
	}
	tv_end("sroa3", fn, tv);
	ssacheck(fn);
	if (!skip("jthread")) {
		tv = tv_begin(fn);
		jthread(fn);
		tv_end("jthread", fn, tv);
		ssacheck(fn);
	}
}

/* Loops over small local arrays go (unroll.c), and the arrays with them:
 * their elements are values from here on, which the scalar passes see for
 * the first time. Not validated (tv): it compares block by block */
static void
unrollall(Fn *fn)
{
	int r;

	filluse(fn);
	for (r=0; r<64 && unroll(fn); r++) {
		fillcfg(fn);
		filluse(fn);
		filldom(fn);
		ssacheck(fn);
		run_pass(PSGvn, fn);
		fillcfg(fn);
		simplcfg(fn);
		filluse(fn);
		filldom(fn);
	}
	if (!r)
		return;
	splitagain(fn);
	untype(fn);
	filldom(fn);
	filluse(fn);
	run_pass(PSRanges, fn);
	run_pass(PSCombine0, fn);
	run_pass(PSGvn, fn);
	fillcfg(fn);
	simplcfg(fn);
	filluse(fn);
	filldom(fn);
	fillloop(fn);
	fillalias(fn);
	loadopt(fn);
	filluse(fn);
	ssacheck(fn);
}

static int
isfpr(Ref r)
{
	return isreg(r) && (int)r.val >= T.fpr0 && (int)r.val < T.fpr0 + T.nfpr;
}

/* does the integer store i store a float? The ABI lowering writes an
 * aggregate's FP registers so: the emitters look at the register alone */
static int
fpstore(Fn *fn, Ins *i)
{
	if (i->op != Ostorew && i->op != Ostorel)
		return 0;
	return isreg(i->arg[0]) ? isfpr(i->arg[0])
		: rtype(i->arg[0]) == RTmp && KBASE(fn->tmp[i->arg[0].val].cls) == 1;
}

/* a load into a machine register, or a store of one, through a temporary:
 * split and promoted, the access may become any instruction, and only a
 * copy may name a register here */
static void
regmoves(Fn *fn)
{
	Blk *b;
	Ins *ins, *i;
	Ref r;
	uint n, nins;

	/* the lowering made its temporaries before it knew their class */
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && !isreg(i->to))
				fn->tmp[i->to.val].cls = i->cls;
	for (b=fn->start; b; b=b->link) {
		for (n=0; n<b->nins; n++) {
			i = &b->ins[n];
			if ((isload(i->op) && isreg(i->to))
			|| (isstore(i->op) && (isreg(i->arg[0]) || fpstore(fn, i))))
				break;
		}
		if (n == b->nins)
			continue;
		ins = vnew(0, sizeof(Ins), PFn);
		nins = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			Ins a = *i, c;

			memset(&c, 0, sizeof c);
			c.op = Ocopy;
			if (isload(i->op) && isreg(i->to)) {
				if (i->op == Oload && isfpr(i->to))
					a.cls |= Ks;  /* Kw, Kl: the same width */
				r = newtmp("abr", a.cls, fn);
				c.cls = a.cls;
				c.to = i->to;
				c.arg[0] = r;
				a.to = r;
				addins(&ins, &nins, &a);
				addins(&ins, &nins, &c);
				continue;
			}
			if (isstore(i->op) && isreg(i->arg[0])) {
				c.cls = optab[i->op].argcls[0][0];
				if (fpstore(fn, i))
					c.cls |= Ks;
				r = newtmp("abr", c.cls, fn);
				c.to = r;
				c.arg[0] = i->arg[0];
				a.arg[0] = r;
				addins(&ins, &nins, &c);
			}
			/* the passes below take the slot apart as an integer */
			if (isstore(i->op) && fpstore(fn, i)) {
				c.op = Ocast;
				c.cls = optab[i->op].argcls[0][0];
				c.to = newtmp("abr", c.cls, fn);
				c.arg[0] = a.arg[0];
				a.arg[0] = c.to;
				addins(&ins, &nins, &c);
			}
			addins(&ins, &nins, &a);
		}
		b->ins = ins;
		b->nins = nins;
	}
}

/* The ABI lowering moves a small aggregate between its slot and the
 * registers it is passed or returned in, a word at a time, so a T!E built
 * for a ret or taken from a call is stored and loaded straight back. Those
 * slots have no other use left: split and promote them once more. */
static void
abiregs(Fn *fn)
{
	int n;

	n = nslot(fn);
	if (!n)
		return;
	regmoves(fn);
	fillcfg(fn);
	filluse(fn);
	addrcopy(fn);
	filluse(fn);
	sroa_abi = 1;
	sroa(fn);
	sroa_abi = 0;
	filluse(fn);
	promote(fn);
	filluse(fn);
	if (nslot(fn) == n)
		return;
	ssa_again = 1;
	ssa(fn);
	ssa_again = 0;
	latetidy(fn);
}

static void
func_body(Sink *sink, Fn *fn)
{
	Driver *dr = (Driver *)sink;
	uint n;
	int vol;

	/* Zork reports from the passes below name this function (Z10) */
	sigil_curfn = fn->name;
	sigil_curfn_line = fn->srcline;
	/* SIGIL_ZORK_SELFTEST: die in the first function, to test the E035
	 * report and its repro (tests/harness/toolchain.sig, sigil E035) */
	if (getenv("SIGIL_ZORK_SELFTEST"))
		die("self-test of the internal-error report");
	if (fn->pmode != PM_Avail && dr->nsymfns == dr->csymfns) {
		dr->csymfns = dr->csymfns ? 2 * dr->csymfns : 16;
		dr->symfns = realloc(dr->symfns, dr->csymfns * sizeof dr->symfns[0]);
		if (!dr->symfns)
			die("out of memory");
	}
	if (fn->pmode != PM_Avail)
		dr->symfns[dr->nsymfns++] = strdup(fn->name);

	if (dr->dbg)
		fprintf(stderr, "**** Function %s ****", fn->name);
	if (debug['P']) {
		fprintf(stderr, "\n> After parsing:\n");
		printfn(fn, stderr);
	}
	/* sigIL SSA verifier (book 28.7).  S072/S073 run before fillcfg
	 * (whose fixphis asserts on malformed phis); S070/S071 run after
	 * filldom.  Malformed input (undefined blocks, use-before-def,
	 * bad classes, incomplete phis) is reported with the book's
	 * S-coded diagnostics instead of a downstream crash. */
	/* QBE IL may assign a temporary more than once (ssa() builds SSA
	 * form below), so the verifier only applies to sigIL input. */
	if (dr->in_sigil)
		verify_pre(fn);
	T.abi0(fn);
	fillcfg(fn);
	filluse(fn);
	filldom(fn);
	if (dr->in_sigil)
		verify(fn);
	if (optlevel >= 1)
		memcall(fn);
	if (optlevel >= 1)
		mathcall(fn);
	addrcopy(fn);
	qsplit(fn);
	if (optlevel >= 1 && !skip("sroa")) {
		Fn *tv = tv_begin(fn);
		filluse(fn);
		if (sroa(fn))
			filluse(fn);
		tv_end_nossa("sroa", fn, tv);
	}
	promote(fn);
	/* a pointer to a local, held in a local (an inlined helper's
	 * parameter, &r), is promoted only now: its slot can split this time */
	if (optlevel >= 1 && !skip("sroa") && nslot(fn)) {
		Fn *tv = tv_begin(fn);
		filluse(fn);
		addrcopy(fn);
		filluse(fn);
		if (sroa(fn))
			filluse(fn);
		promote(fn);
		tv_end_nossa("sroa2", fn, tv);
	}
	filluse(fn);
	{
		Fn *tv = tv_begin(fn);
		ssa(fn);
		filluse(fn);
		tv_end_nossa("ssa", fn, tv);
	}
	ssacheck(fn);
	/* small leaf functions seen earlier in the file go into their calls
	 * (inline.c); this one is kept for later callers when it is one */
	if (optlevel >= 2 && !skip("rocall")) {
		Fn *tv = tv_begin(fn);
		licm_rocalls(fn);
		tv_end("rocall", fn, tv);
	}
	if (optlevel >= 1 && !skip("inline")) {
		Fn *tv = tv_begin(fn);
		int mem = inl_apply(fn);
		tv_end_inline(fn, tv);
		ssacheck(fn);
		if (mem && !skip("inlsroa"))
			splitagain(fn);
		else if (optlevel >= 2 && !skip("jthread") && !skip("jtall")
		&& threadable(fn)) {
			tv = tv_begin(fn);
			jthread(fn);
			tv_end("jthread", fn, tv);
			ssacheck(fn);
		}
		untype(fn);
		inl_capture(fn);
	}
	if (optlevel >= 2 && !skip("rocall"))
		ro_note(fn);
	if (fn->pmode == PM_Avail) {
		/* another module's body: kept above for inlining, emitted there */
		freeall();
		return;
	}
	if (optlevel >= 1 && !gflag && !skip("inline") && inl_defer(fn)) {
		/* a non-exported helper: emitted at the end of the file
		 * (inl_flush) only if some call was not inlined */
		dr->nsymfns--;
		freeall();
		return;
	}
	if (dr->in_sigil)
		verify_sigil_ssa(fn);
	/* -O gating (book 29.12 / ch. 26):
	 *   -O2 (default): full pipeline (loadopt, coalesce, gvn, gcm, ifconv)
	 *   -O1: basic only (loadopt, coalesce)
	 *   -O0: none of the optimization passes (still correct: ssa, abi,
	 *        isel, spill, rega all run). */
	if (optlevel >= 1) {
		Fn *tv = tv_begin(fn);
		fillalias(fn);
		loadopt(fn);
		filluse(fn);
		tv_end("loadopt", fn, tv);
		tv = tv_begin(fn);
		fillalias(fn);
		coalesce(fn);
		filluse(fn);
		tv_end("coalesce", fn, tv);
	}
	lowerprov(fn);
	filldom(fn);
	ssacheck(fn);
	if (optlevel >= 2) {
		/* before anything regroups 32-bit adds. Not validated (tv): it
		 * relies on the sums not overflowing */
		if (!skip("nswext") && T.ptrsz != 4) {
			nswext(fn);
			ssacheck(fn);
		}
		run_pass(PSRanges, fn);
		run_pass(PSCombine0, fn);
		run_pass(PSEgraph, fn);
		if (!skip("loadopt")) {
			Fn *tv = tv_begin(fn);
			fillloop(fn);
			fillalias(fn);
			loadopt(fn);
			filluse(fn);
			tv_end("loadopt", fn, tv);
			ssacheck(fn);
		}
		run_pass(PSGvn, fn);
		fillcfg(fn);
		simplcfg(fn);
		filluse(fn);
		filldom(fn);
		if (!skip("castmem")) {
			Fn *tv = tv_begin(fn);
			castmem(fn);
			tv_end("castmem", fn, tv);
		}
		/* gvn merges address temps computed twice (C's p[i][j] in
		 * both arms of ?:), so loads loadopt could not match before
		 * now share an address: a second round removes them, and
		 * ifconvert can then turn the diamond into a select */
		if (!skip("loadopt2")) {
			int n;
			Fn *tv = tv_begin(fn);
			filluse(fn);
			fillloop(fn);
			fillalias(fn);
			n = loadopt(fn);
			filluse(fn);
			tv_end("loadopt2", fn, tv);
			ssacheck(fn);
			/* the values the removed loads fed now repeat (the
			 * p[i][k]+p[k][j] in both arms): one more gvn merges them */
			if (n) {
				run_pass(PSGvn, fn);
				fillcfg(fn);
				simplcfg(fn);
				filluse(fn);
				filldom(fn);
			}
		}
		if (!skip("unroll"))
			unrollall(fn);
		run_pass(PSGcm, fn);
		filluse(fn);
		ssacheck(fn);
		if (pass_on(PSLicm)) {
			Fn *tv = tv_begin(fn);
			phisimpl(fn, 0);
			licm(fn);
			tv_end("licm", fn, tv);
			ssacheck(fn);
		}
		if (pass_on(PSLicm) && !skip("loopdel")) {
			int r;
			filluse(fn);
			heapdel(fn);
			for (r=0; r<16; r++) {
				Fn *tv = tv_begin(fn);
				if (!loopdel(fn)) {
					tv_end("loopdel", fn, tv);
					break;
				}
				fillcfg(fn);
				filldom(fn);
				filluse(fn);
				tv_end("loopdel", fn, tv);
				ssacheck(fn);
				licm(fn);
				ssacheck(fn);
			}
		}
		if (pass_on(PSLicm) && !skip("idxgroup")) {
			Fn *tv = tv_begin(fn);
			idxgroup(fn);
			tv_end("idxgroup", fn, tv);
			ssacheck(fn);
		}
		run_pass(PSRemtests, fn);
		if (run_pass(PSLinrec, fn)) {
			filluse(fn);
			ssacheck(fn);
		}
		if (T.cansel && pass_on(PSIfconvert)) {
			Fn *tv = tv_begin(fn);
			ifconvert(fn);
			tv_end("ifconvert", fn, tv);
			fillcfg(fn);
			filluse(fn);
			filldom(fn);
			ssacheck(fn);
		}
		run_pass(PSCombine1, fn);
		if (run_pass(PSLoopvec, fn))
			ssacheck(fn);
		/* after loopvec: what it left runs one lane at a time */
		if (!skip("loopfwd")) {
			Fn *tv;
			/* the block numbers in use and dom info are the cfg's: where
			 * ifconvert does not run (rv64), a block may go only here */
			fillcfg(fn);
			filluse(fn);
			filldom(fn);
			tv = tv_begin(fn);
			if (loopfwd(fn))
				sweepaddr(fn);
			tv_end("loopfwd", fn, tv);
			ssacheck(fn);
		}
	}
	if (optlevel >= 2 && !skip("slp")) {
		Fn *tv;
		fillcfg(fn);
		filluse(fn);
		filldom(fn);
		filldepth(fn);
		fillloop(fn);
		tv = tv_begin(fn);
		slp(fn);
		tv_end("slp", fn, tv);
		ssacheck(fn);
	}
	if (optlevel >= 1 && pass_on(PSPhisimpl1)) {
		phisimpl(fn, 1);
		filluse(fn);
	}
	vol = devolatile(fn);
	if (T.ptrsz == 4 || legal64) {
		legalize64(fn);
		filluse(fn);
		ssacheck(fn);
		if (debug['X']) {
			fprintf(stderr, "\n> After legalization:\n");
			printfn(fn, stderr);
			return; /* dev: stop here, no code is emitted */
		}
	}
	T.abi1(fn);
	simpl(fn);
	if (optlevel >= 2 && T.ptrsz != 4 && !gflag && !vol && !skip("abiregs"))
		abiregs(fn);
	fillcfg(fn);
	filluse(fn);
	if (optlevel >= 2 && !skip("latestep"))
		latestep(fn);
	T.isel(fn);
	if (optlevel >= 1)
		run_pass(PSRemat, fn);
	fillcfg(fn);
	filllive(fn);
	fillloop(fn);
	fillcost(fn);
	/* -g (D3): at -O0, force one stack slot per source variable, so
	 * every definition spills to it and .debug_info can name a stable
	 * DW_OP_fbreg location for each local/param (book 26.2: "stack
	 * offsets mapped to names").  At -O1/-O2 the slots are left to
	 * spill(), so rega can keep named temps in registers and dwarf.c
	 * emits DW_OP_regN / .debug_loclists ranges for them instead. */
	if (gflag && fn->dbg && optlevel == 0) {
		uint v, t;
		if (fn->slot & 1)
			fn->slot++;
		for (v = 0; v < (uint)fn->dbg->nvars; v++) {
			DwarfVar *dv = &fn->dbg->vars[v];
			int s = fn->slot;
			fn->slot += 2;
			dv->slot = s;
			for (t = Tmp0; t < fn->ntmp; t++)
				if (fn->tmp[t].name
				&& dwarf_same_var(fn->tmp[t].name, dv->name))
					fn->tmp[t].slot = s;
		}
	}
	spill(fn);
	rega(fn);
	fillcfg(fn);
	simpljmp(fn);
	/* -g keeps one copy of each block's code for the variable ranges */
	if (optlevel >= 2 && !gflag) {
		fillcfg(fn);
		run_pass(PSRotloops, fn);
	}
	fillcfg(fn);
	if (optlevel >= 2 && !gflag && strncmp(T.name, "arm64", 5) == 0)
		regcprop(fn);
	assert(fn->rpo[0] == fn->start);
	for (n=0;; n++)
		if (n == fn->nblk-1) {
			fn->rpo[n]->link = 0;
			break;
		} else
			fn->rpo[n]->link = fn->rpo[n+1];
	if (!dr->dbg) {
		T.emitfn(fn, dr->outf);
		fprintf(dr->outf, "/* end function %s */\n\n", fn->name);
	} else
		fprintf(stderr, "\n");
	freeall();
}

static void
dbgfile(Sink *sink, char *fn)
{
	emitdbgfile(fn, ((Driver *)sink)->outf);
}

/* Function symtab + debug flag (book 26.2, panic backtraces). Always
 * emitted so the panic runtime (rt_<target>.sigil) links uniformly; the
 * symbols are weak, so a program linked from several sigil outputs
 * (one per module, book 18.12) keeps one table instead of clashing;
 * __sigil_debug is 1 only when -g, which is when the .cfi directives
 * also produced .eh_frame for glibc's backtrace() to walk. Entries are
 * 24 bytes: { char *name, uint64 start, uint64 size }. */
static void
emit_symtab(Driver *dr, FILE *f)
{
	size_t i;

	/* The table and its name strings are read-only after relocation. Use
	 * .data.rel.ro so PIE linkers can apply address relocations before RELRO
	 * makes the mapping read-only. Keep them out of ordinary .data so
	 * constrained targets do not pay for every function's name there. */
	if (T.apple)
		fputs(".data\n", f);
	else
		fprintf(f, ".section .data.rel.ro.sigil_symtab,\"aw\",%cprogbits\n",
		        T.at ? T.at : '@');
	fprintf(f, ".balign 8\n.weak __sigil_debug\n"
	            "__sigil_debug:\n\t.quad %d\n\n", gflag ? 1 : 0);
	fprintf(f, ".balign 8\n.weak __sigil_nsym\n__sigil_nsym:\n"
	            "\t.quad %zu\n\n", dr->nsymfns);
	fputs(".balign 8\n.weak __sigil_symtab\n__sigil_symtab:\n", f);
	for (i = 0; i < dr->nsymfns; i++)
		if (T.ptrsz == 4) /* 24-byte entries of 32-bit words, high words 0 */
			fprintf(f, "\t.int .Ls%zu, 0, %s, 0, .Lend_%s - %s, 0\n",
				i, dr->symfns[i], dr->symfns[i], dr->symfns[i]);
		else
			fprintf(f, "\t.quad .Ls%zu, %s, .Lend_%s - %s\n",
				i, dr->symfns[i], dr->symfns[i], dr->symfns[i]);
	fputc('\n', f);
	for (i = 0; i < dr->nsymfns; i++)
		fprintf(f, ".Ls%zu:\n\t.asciz \"%s\"\n\n", i, dr->symfns[i]);
}

/* --ctx-query NAME (sigma/compiler/infrastructure/context/ask): the backend's
 * own answer about the target, so the compiler's phases ask it instead of
 * restating what it knows. One line on stdout; 2 for an unknown name. */
static int
ctx_query(char *name)
{
	if (strcmp(name, "ptr_bytes") == 0)
		printf("%d\n", T.ptrsz ? T.ptrsz : 8);
	else if (strcmp(name, "gprs") == 0)
		printf("%d\n", T.ngpr);
	else if (strcmp(name, "fprs") == 0)
		printf("%d\n", T.nfpr);
	else if (strcmp(name, "csel") == 0)
		printf("%d\n", T.cansel ? 1 : 0);
	else if (strcmp(name, "name") == 0)
		printf("%s\n", T.name);
	else {
		zork_report(ZORK_DRIVER, "D051", 0, 0, 0, "unknown context query '%s' (ptr_bytes, gprs, fprs, csel, name)", name);
		return 2;
	}
	return 0;
}

int avx2;
int reassoc;

int
main(int ac, char *av[])
{
	Target **t;
	FILE *inf, *hf;
	char *f, *sep;
	int c;

	/* the command line, for an internal error's repro note */
	{
		size_t len = 1;
		for (int i = 0; i < ac; i++)
			len += strlen(av[i]) + 3;
		sigil_cmdline = malloc(len);
		if (sigil_cmdline) {
			sigil_cmdline[0] = 0;
			for (int i = 0; i < ac; i++) {
				if (i)
					strcat(sigil_cmdline, " ");
				strcat(sigil_cmdline, av[i]);
			}
		}
	}

	/* SIGIL_EG_SMT=<dir>: the e-graph rules' proof obligations
	 * (egraph.c), written before anything else */
	{
		char *egdir = getenv("SIGIL_EG_SMT");
		if (egdir && *egdir) {
			int n = eg_smt(egdir);
			if (n < 0)
				exit(1);
			/* and the pass's reading of the same table */
			if (eg_selftest() > 0)
				exit(1);
			fprintf(stderr, "egraph: %d SMT obligations in %s\n", n, egdir);
		}
	}

	int force_sigil = 0;
	int object_mode = 0;
	int ptrsz_opt = 0;      /* -P */
	char **avail = 0;       /* --avail: imported modules' .inl files */
	uint navail = 0;
	char *inl_out = 0;      /* --inl-out: this module's inlinable bodies */
	char *objbuf = 0;       /* --object: the captured assembly text */
	size_t objlen = 0;
	ObjELF *streamobj = 0;  /* --object as a stream: its object */
	char *asmcmd = 0;       /* --assembler <path> */
	char *sysroot = 0;      /* --sysroot <path> */
	char *outname = 0;      /* -o <file> (assembly, or object with --assembler) */
	char *assembly_output = 0; /* --assembly-output <path>: retain the staged assembly */
	char *append_assembly = 0; /* --append-assembly <path>: append GAS directives before assembly */
	char *entry = 0;        /* -e <sym>: emit a no-libc _start calling <sym> (29.5.4) */
	SigilUnit *unit = sigil_unit_new(); /* the sigIL inputs' shared state */
	Driver drv = { .sink = { dbgfile, data, func } }, *dr = &drv;
	EmitStream es = {0};    /* --object as a stream (emit_as) */
	OC oc = {0};            /* the counted output (bufout_init); main never returns */
	char *ctxq = 0; /* --ctx-query NAME: answer a toolchain-context question */
	char *asmtmp = 0, *objname = 0; /* --assembler staging (book 29.11) */
	static struct option longopts[] = {
		{ "target",    required_argument, 0, 't'   },
		{ "sysroot",   required_argument, 0, 1000 },
		{ "assembler", required_argument, 0, 1001 },
		{ "ctx-query", required_argument, 0, 1002 },
		{ "small-image", no_argument,     0, 1003 },
		{ "pic",         optional_argument, 0, 1008 },
		{ "strict-aliasing", no_argument,   0, 1090 },
		{ "avx2",      no_argument,       0, 1004 },
		{ "reassoc",   no_argument,       0, 1009 },
		{ "assembly-output", required_argument, 0, 1005 },
		{ "append-assembly", required_argument, 0, 1006 },
		{ "object", no_argument, 0, 1007 },
		{ "avail", required_argument, 0, 1011 },
		{ "inl-out", required_argument, 0, 1012 },
		{ "help",    no_argument, 0, 'h' },
		{ "version", no_argument, 0, 1010 },
		{ 0, 0, 0, 0 }
	};
	T = Deftgt;
	dr->outf = stdout;
	while ((c = getopt_long(ac, av, "shd:o:t:e:gFLO:P:", longopts, 0)) != -1)
		switch (c) {
		case 1000:
			sysroot = optarg;
			break;
		case 1010:
			/* the toolchain's version: sigc, sigil, sigld and sigcc
			 * print the same one */
			printf("sigil 0.2 (Sigma backend)\n");
			exit(0);
		case 1001:
			asmcmd = optarg;
			break;
		case 1011:
			/* another module's inlinable bodies (its .inl): parsed
			 * first, kept for inlining, never emitted */
			avail = realloc(avail, (navail + 1) * sizeof *avail);
			if (!avail)
				die("out of memory");
			avail[navail++] = optarg;
			break;
		case 1012:
			inl_out = optarg;
			break;

		case 1002:
			ctxq = optarg;
			break;
		case 1004:
			/* amd64: 32-byte vectors in ymm registers (book 29.15.8) */
			avx2 = 1;
			break;
		case 1009:
			/* float reductions may be reordered (loopvec.c) */
			reassoc = 1;
			break;
		case 1005:
			assembly_output = optarg;
			break;
		case 1006:
			append_assembly = optarg;
			break;
		case 1007:
			object_mode = 1;
			break;
		case 1090:
			/* --strict-aliasing: accesses of different scalar
			 * types do not alias (C's rule; licm.c) */
			strict_aliasing = 1;
			break;
		case 1008:
			/* --pic: executables; --pic=shared: shared libraries
			 * too (general-dynamic TLS) */
			if (!optarg)
				picflag = 1;
			else if (!strcmp(optarg, "shared"))
				picflag = 2;
			else
				die("--pic takes no value or 'shared'");
			break;
		case 1003:
			/* the linker context says the image fits adr's reach
			 * (sigld --ctx-query image_bytes): one adr per address */
			smallimage = 1;
			break;
		case 's':
			force_sigil = 1;
			break;
		case 'g':
			gflag = 1;
			break;
		case 'F':
			fsections = 1;
			break;
		case 'L':
			/* dev: legalize 64-bit values into 32-bit halves on any
			 * target, for testing the pass on a 64-bit host */
			legal64 = 1;
			break;
		case 'P':
			/* dev: the pointer width in bytes (4 or 8), overriding the
			 * target's. A 32-bit width has no backend yet; it is for
			 * -S / middle-end checks of the 32-bit lowering. */
			if (strcmp(optarg, "4") != 0 && strcmp(optarg, "8") != 0) {
				zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "-P takes 4 or 8");
				exit(1);
			}
			ptrsz_opt = atoi(optarg);
			break;
		case 'O':
			if (strcmp(optarg, "0") == 0)
				optlevel = 0;
			else if (strcmp(optarg, "1") == 0)
				optlevel = 1;
			else if (strcmp(optarg, "2") == 0)
				optlevel = 2;
			else {
				zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "unknown optimization level '-O%s'", optarg);
				exit(1);
			}
			break;
		case 'd':
			for (; *optarg; optarg++)
				if (isalpha(*optarg)) {
					debug[toupper(*optarg)] = 1;
					dr->dbg = 1;
				}
			break;
		case 'o':
			outname = optarg;
			break;
		case 'e':
			entry = optarg;
			break;
		case 't':
			if (strcmp(optarg, "?") == 0) {
				puts(T.name);
				exit(0);
			}
			/* book 29.11: --target accepts GNU triples as well as the
			 * internal target names */
			{
				size_t tp;
				for (tp = 0; triples[tp].triple; tp++)
					if (strcmp(optarg, triples[tp].triple) == 0) {
						optarg = triples[tp].name;
						break;
					}
			}
			for (t=tlist;; t++) {
				if (!*t) {
					zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "unknown target '%s'", optarg);
					exit(1);
				}
				if (strcmp(optarg, (*t)->name) == 0) {
					T = **t;
					break;
				}
			}
			break;
		case 'h':
		default:
			hf = c != 'h' ? stderr : stdout;
			fprintf(hf, "%s [OPTIONS] {file.ssa, file.sigil, -}\n", av[0]);
			fprintf(hf, "\t%-11s prints this help\n", "-h, --help");
			fprintf(hf, "\t%-11s prints the version\n", "--version");
			fprintf(hf, "\t%-11s force sigIL mode\n", "-s");
			fprintf(hf, "\t%-11s output to file\n", "-o file");
			fprintf(hf, "\t%-11s emit a no-libc _start calling <sym>\n", "-e <sym>");
			fprintf(hf, "\t%-11s emit DWARF line info (.file/.loc)\n", "-g");
			fprintf(hf, "\t%-11s optimization level 0, 1, or 2 (default 2)\n", "-O<level>");
			fprintf(hf, "\t%-11s generate for a target among:\n", "-t <target>");
			fprintf(hf, "\t%-11s ", "");
			for (t=tlist, sep=""; *t; t++, sep=", ") {
				fprintf(hf, "%s%s", sep, (*t)->name);
				if (*t == &Deftgt)
					fputs(" (default)", hf);
			}
			fprintf(hf, "\n");
			fprintf(hf, "\t%-11s alias for -t (GNU triples like\n", "--target");
			fprintf(hf, "\t%-11s aarch64-linux-gnu are mapped) (29.11)\n", "");
			fprintf(hf, "\t%-11s assemble the output with <path>; -o names\n", "--assembler");
			fprintf(hf, "\t%-11s the object file (29.11)\n", "");
			fprintf(hf, "\t%-11s target system root passed to the assembler\n", "--sysroot");
			fprintf(hf, "\t%-11s as --sysroot=<path> (29.11)\n", "");
			fprintf(hf, "\t%-11s retain staged assembly at <path> (with --assembler)\n", "--assembly-output");
			fprintf(hf, "\t%-11s append GAS directives from <path> before assembly\n", "--append-assembly");
			fprintf(hf, "\t%-11s emit a native ELF ET_REL object\n", "--object");
			fprintf(hf, "\t%-11s position-independent code: data and thread-locals\n", "--pic");
			fprintf(hf, "\t%-11s defined elsewhere go through the GOT;\n", "");
			fprintf(hf, "\t%-11s --pic=shared: every thread-local general-dynamic\n", "");
			fprintf(hf, "\t%-11s accesses of different scalar types never alias\n", "--strict-aliasing");
			fprintf(hf, "\t%-11s (C's rule; `load any`/`store any` alias all)\n", "");
			fprintf(hf, "\t%-11s dump debug information\n", "-d <flags>");
			fprintf(hf, "\t%-11s print a backend fact for the target and exit\n", "--ctx-query");
			fprintf(hf, "\t%-11s amd64: use AVX2 (32-byte vectors in ymm)\n", "--avx2");
			fprintf(hf, "\t%-11s let float sums and products reassociate (vectorize them)\n", "--reassoc");
			fprintf(hf, "\t%-11s (ptr_bytes gprs fprs csel name)\n", "");
			exit(c != 'h');
		}
	if (ctxq)
		exit(ctx_query(ctxq));
	if (object_mode) {
		if (asmcmd)
			die("--object cannot be combined with an external assembler");
		if (!as_arch_for(T.name))
			die("--object is not implemented for target '%s'", T.name);
	}

	/* open the output: plain mode writes assembly to -o (or stdout);
	 * with --assembler, -o names the object file and the assembly is
	 * staged to a temp file the driver feeds to the assembler (29.11) */
	if (assembly_output && !asmcmd && !object_mode)
		die("--assembly-output requires --assembler or --object");
	if (append_assembly && !asmcmd && !object_mode)
		die("--append-assembly requires --assembler or --object");
	if (object_mode && !assembly_output && !getenv("SIGIL_OBJECT_TEXT")
	&& !dr->dbg) {
		/* the built-in assembler takes the backend's statements as they
		 * are made (emit_as); the object is written at the end */
		cookie_io_functions_t ops = {0, as_stream_write, 0, 0};
		streamobj = objelf_create(as_arch_for(T.name)->target());
		if (!streamobj)
			die("cannot initialize ELF object writer");
		es.as = as_open(as_arch_for(T.name),
			av[optind] ? av[optind] : "-", streamobj);
		emit_as = &es;
		dr->outf = es.f = fopencookie(&es, "w", ops);
		if (!dr->outf)
			die("cannot open the assembler stream for --object");
		static char sbuf[1 << 16]; /* explicit: see bufout_init */
		setvbuf(dr->outf, sbuf, _IOFBF, sizeof sbuf);
	} else if (object_mode) {
		/* the backends write GAS text as usual; the built-in assembler
		 * (as/) turns the captured text into an ELF ET_REL at the end */
		dr->outf = open_memstream(&objbuf, &objlen);
		if (!dr->outf)
			die("cannot capture assembly for --object");
	} else if (asmcmd && assembly_output) {
		dr->outf = fopen(assembly_output, "w");
		if (!dr->outf)
			die("cannot open assembly output '%s'", assembly_output);
		asmtmp = strdup(assembly_output);
		if (!asmtmp)
			die("out of memory");
		objname = outname ? outname : "a.out";
	} else if (asmcmd) {
		char tmpl[] = "/tmp/sigilXXXXXX";
		int fd = mkstemp(tmpl);
		if (fd < 0)
			die("cannot create temp assembly file");
		dr->outf = fdopen(fd, "w");
		if (!dr->outf)
			die("fdopen failed");
		asmtmp = strdup(tmpl);
		objname = outname ? outname : "a.out";
	} else if (outname && strcmp(outname, "-") != 0) {
		dr->outf = fopen(outname, "w");
		if (!dr->outf) {
			zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "cannot open '%s' for writing", outname);
			exit(1);
		}
	}
	if (ptrsz_opt)
		T.ptrsz = ptrsz_opt;
	int first_optind = optind;
	if (!object_mode)
		bufout_init(dr, &oc);
	dwarf_init();
	/* one section per function on ELF targets: the linker's unit of
	 * placement, garbage collection and incremental relinking (sigld) */
	if (!T.apple)
		fsections = 1;
	/* sigld does not relax: keep the assembler from leaving R_RISCV_ALIGN
	 * padding for the linker to delete */
	if (!dr->dbg && strcmp(T.name, "rv64") == 0)
		fputs(".option norelax\n", dr->outf);
	/* --avail: the imported modules' bodies, before every caller */
	if (optlevel >= 1 && !gflag && !skip("inline") && !skip("xinline")) {
		uint ai;
		char **ftxt = 0;
		size_t *flen = 0;
		int mi, filt = navail > 0 && !skip("availfilter") && optind < ac;
		for (mi = optind; filt && mi < ac; mi++)
			if (strcmp(av[mi], "-") == 0)
				filt = 0; /* stdin: read once, by the parser */
		if (filt)
			ftxt = avail_filter(avail, navail, &av[optind], ac - optind, &flen);
		for (ai = 0; ai < navail; ai++) {
			if (filt) {
				if (!ftxt[ai] || !flen[ai])
					continue;
				inf = fmemopen(ftxt[ai], flen[ai], "r");
			} else
				inf = fopen(avail[ai], "r");
			if (!inf)
				continue; /* a module with nothing to offer */
			dr->in_sigil = 1;
			inf = inl_reorder(inf, PM_Avail);
			parse_sigil(unit, inf, avail[ai], &dr->sink, PM_Avail);
			fclose(inf);
			inl_reorder_done();
		}
	}
	do {
		f = av[optind];
		if (!f || strcmp(f, "-") == 0) {
			inf = stdin;
			f = "-";
		} else {
			inf = fopen(f, "r");
			if (!inf) {
				zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "cannot open '%s'", f);
				exit(1);
			}
		}
		if (optind == first_optind)
			dwarf_set_cu_name(f);
		char *dot = strrchr(f, '.');
		int is_sigil = force_sigil || (dot && strcmp(dot, ".sigil") == 0);
		dr->in_sigil = is_sigil;
		/* callees before callers, so that inline.c sees them first */
		if (is_sigil && optlevel >= 1 && !gflag && !skip("inline"))
			inf = inl_reorder(inf, PM_Normal);
		if (is_sigil)
			parse_sigil(unit, inf, f, &dr->sink, PM_Normal);
		else
			parse(inf, f, &dr->sink);
		fclose(inf);
		inl_reorder_done();
		if (is_sigil && optlevel >= 1 && !gflag && !skip("inline"))
			inl_flush(unit, f, &dr->sink);
	} while (++optind < ac);
	/* SIGIL_SKIP=xinline: no cross-module inlining, either way (an
	 * empty .inl: an edited body changes no importer) */
	if (inl_out)
		inl_write(inl_out, skip("xinline"));
	/* the limb-band helpers, once, if any sigIL input used them */
	dr->in_sigil = 1;
	sigil_finish(unit, &dr->sink);
	if (!dr->dbg) {
		sigil_emit_portable(dr->outf);
		sigil_emit_tlsgd(unit, dr->outf);
		sigil_emit_weak(unit, dr->outf);
	}

	if (!dr->dbg) {
		if (entry) {
			if (!T.emitstart) {
				zork_report(ZORK_DRIVER, "D053", 0, 0, 0,
					"target '%s' has no no-libc entry point", T.name);
				exit(1);
			}
			start_tls = sigil_defines(unit, "__sigma_tls_init");
			T.emitstart(dr->outf, entry);
		}
		T.emitfin(dr->outf);
	}
	if (gflag)
		dwarf_finish(dr->outf);
	if (!dr->dbg)
		emit_symtab(dr, dr->outf);
	if (object_mode && append_assembly && !dr->dbg) {
		FILE *af = fopen(append_assembly, "rb");
		char abuf[8192];
		size_t an;
		if (!af)
			die("cannot open appended assembly '%s'", append_assembly);
		while ((an = fread(abuf, 1, sizeof abuf, af)) > 0)
			if (fwrite(abuf, 1, an, dr->outf) != an)
				die("cannot append assembly from '%s'", append_assembly);
		if (ferror(af))
			die("cannot read appended assembly '%s'", append_assembly);
		fclose(af);
	}
	if (object_mode && !dr->dbg && emit_as) {
		FILE *of = stdout;
		if (fclose(dr->outf) != 0)
			die("--object: assembly failed");
		if (es.ncarry) {
			/* an unterminated last line */
			if (as_text(es.as, es.carry, es.ncarry)
			|| as_text(es.as, "\n", 1))
				die("--object: assembly failed");
		}
		if (as_close(es.as) != 0)
			die("--object: assembly failed");
		emit_as = 0;
		if (outname && strcmp(outname, "-") != 0) {
			of = fopen(outname, "wb");
			if (!of)
				die("cannot open object output '%s'", outname);
		}
		if (objelf_write(streamobj, of) != 0)
			die("cannot write ELF object output");
		if (of != stdout && fclose(of) != 0)
			die("cannot close ELF object output");
		objelf_destroy(streamobj);
		exit(0);
	}
	if (object_mode && !dr->dbg) {
		FILE *of = stdout;
		ObjELF *obj;
		const AsArch *arch = as_arch_for(T.name);
		if (fclose(dr->outf) != 0)
			die("cannot capture assembly for --object");
		if (assembly_output) {
			FILE *sf = fopen(assembly_output, "wb");
			if (!sf)
				die("cannot open assembly output '%s'", assembly_output);
			if (fwrite(objbuf, 1, objlen, sf) != objlen)
				die("cannot write assembly output '%s'", assembly_output);
			if (fclose(sf) != 0)
				die("cannot close assembly output '%s'", assembly_output);
		}
		{
			/* debugging aid: keep the text the assembler was given */
			char *keep = getenv("SIGIL_OBJECT_TEXT");
			FILE *kf = keep ? fopen(keep, "w") : 0;
			if (kf) {
				fwrite(objbuf, 1, objlen, kf);
				fclose(kf);
			}
		}
		obj = objelf_create(arch->target());
		if (!obj)
			die("cannot initialize ELF object writer");
		if (as_assemble(arch, objbuf, objlen,
			av[first_optind] ? av[first_optind] : "-", obj) != 0)
			die("--object: assembly failed");
		if (outname && strcmp(outname, "-") != 0) {
			of = fopen(outname, "wb");
			if (!of)
				die("cannot open object output '%s'", outname);
		}
		if (objelf_write(obj, of) != 0)
			die("cannot write ELF object output");
		if (of != stdout && fclose(of) != 0)
			die("cannot close ELF object output");
		objelf_destroy(obj);
		free(objbuf);
		exit(0);
	}
	if (append_assembly && !dr->dbg) {
		FILE *af = fopen(append_assembly, "rb");
		char abuf[8192];
		size_t an;
		if (!af)
			die("cannot open appended assembly '%s'", append_assembly);
		while ((an = fread(abuf, 1, sizeof abuf, af)) > 0)
			if (fwrite(abuf, 1, an, dr->outf) != an)
				die("cannot append assembly from '%s'", append_assembly);
		if (ferror(af))
			die("cannot read appended assembly '%s'", append_assembly);
		fclose(af);
	}
	if (!dr->dbg) {
		/* final flush, then record the buffering stats in the output */
		fflush(dr->outf);
		fprintf(oc.real,
			"/* buffered emission: %llu writes, %llu bytes"
			" (%d-byte buffer, book 29.6) */\n",
			oc.writes, oc.bytes, OUTBUF_SZ);
		fflush(oc.real);
	}
	if (asmcmd && !dr->dbg) {
		/* book 29.11: driver assemble step. The assembly was staged to
		 * asmtmp; run `asm [--sysroot=<path>] -o <obj> <tmp>` and remove
		 * the temp. fork/exec avoids shell interpretation of the paths. */
		char *argv[8], sysflag[4096];
		int na = 0, st;
		pid_t pid;
		fclose(dr->outf);
		argv[na++] = asmcmd;
		if (sysroot) {
			snprintf(sysflag, sizeof sysflag, "--sysroot=%s", sysroot);
			argv[na++] = sysflag;
		}
		argv[na++] = "-o";
		argv[na++] = objname;
		argv[na++] = asmtmp;
		argv[na] = 0;
		pid = fork();
		if (pid < 0)
			die("fork failed");
		if (pid == 0) {
			execvp(asmcmd, argv);
			zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "cannot run the assembler '%s'", asmcmd);
			_exit(127);
		}
		waitpid(pid, &st, 0);
		if (!assembly_output)
			unlink(asmtmp);
		if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
			zork_report(ZORK_DRIVER, "D053", 0, 0, 0, "the assembler failed (exit %d)",
				WIFEXITED(st) ? WEXITSTATUS(st) : -1);
			exit(1);
		}
	}

	exit(0);
}
