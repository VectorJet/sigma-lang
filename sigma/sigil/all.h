#ifndef ALL_H
#define ALL_H

#include <assert.h>
#include "../zork/c/zork.h"
#include <inttypes.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAKESURE(what, x) typedef char make_sure_##what[(x)?1:-1]
#define die(...) die_(__FILE__, __VA_ARGS__)

typedef unsigned char uchar;
typedef unsigned int uint;
typedef unsigned long ulong;
typedef unsigned long long bits;

typedef struct BSet BSet;
typedef struct Ref Ref;
typedef struct Op Op;
typedef struct Ins Ins;
typedef struct Phi Phi;
typedef struct Blk Blk;
typedef struct Use Use;
typedef struct Sym Sym;
typedef struct Num Num;
typedef struct Alias Alias;
typedef struct Tmp Tmp;
typedef struct Con Con;
typedef struct Addr Mem;
typedef struct Fn Fn;
typedef struct Typ Typ;
typedef struct Field Field;
typedef struct Dat Dat;
typedef struct Lnk Lnk;
typedef struct Target Target;
struct SigilType;
struct ObjELF;

enum {
	NIns    = 1 << 20,
	NAlign  = 3,
	NField  = 32,
	NBit    = CHAR_BIT * sizeof(bits),
};

struct Target {
	char name[16];
	char apple;
	char windows;
	int gpr0;   /* first general purpose reg */
	int ngpr;
	int fpr0;   /* first floating point reg */
	int nfpr;
	bits rglob; /* globally live regs (e.g., sp, fp) */
	int nrglob;
	int *rsave; /* caller-save */
	int nrsave[2];
	bits (*retregs)(Ref, int[2]);
	bits (*argregs)(Ref, int[2]);
	int (*memargs)(int);
	void (*abi0)(Fn *);
	void (*abi1)(Fn *);
	void (*isel)(Fn *);
	void (*emitfn)(Fn *, FILE *);
	void (*emitstart)(FILE *, const char *); /* no-libc _start stub (29.5.4);
	                                              * calls __sigma_tls_init first when start_tls */
	void (*emitfin)(FILE *);
	void (*emitdwarf)(Fn *, FILE *); /* -g: subprogram DIE + end label (D3) */
	char asloc[4];
	char assym[4];
	int ptrsz;  /* pointer width in bytes; 0 means 8 */
	char at;    /* the assembler's type-symbol prefix: @ (default) or % (ARM) */
	uint cansel:1;
	uint canfsel:1; /* sel1 of s/d (arm64 fcsel) */
};

#define BIT(n) ((bits)1 << (n))

enum {
	RXX = 0,
	Tmp0 = NBit, /* first non-reg temporary */
};

struct BSet {
	uint nt;
	bits *t;
};

struct Ref {
	uint type:3;
	uint val:29;
};

enum {
	RTmp,
	RCon,
	RInt,
	RType, /* last kind to come out of the parser */
	RSlot,
	RCall,
	RMem,
};

#define R        (Ref){RTmp, 0}
#define UNDEF    (Ref){RCon, 0}  /* represents uninitialized data */
#define CON_Z    (Ref){RCon, 1}
#define TMP(x)   (Ref){RTmp, x}
#define CON(x)   (Ref){RCon, x}
#define SLOT(x)  (Ref){RSlot, (x)&0x1fffffff}
#define TYPE(x)  (Ref){RType, x}
#define CALL(x)  (Ref){RCall, x}
#define MEM(x)   (Ref){RMem, x}
#define INT(x)   (Ref){RInt, (x)&0x1fffffff}

static inline int req(Ref a, Ref b)
{
	return a.type == b.type && a.val == b.val;
}

static inline int rtype(Ref r)
{
	if (req(r, R))
		return -1;
	return r.type;
}

static inline int rsval(Ref r)
{
	return ((int)r.val ^ 0x10000000) - 0x10000000;
}

enum CmpI {
	Cieq,
	Cine,
	Cisge,
	Cisgt,
	Cisle,
	Cislt,
	Ciuge,
	Ciugt,
	Ciule,
	Ciult,
	NCmpI,
};

enum CmpF {
	Cfeq,
	Cfge,
	Cfgt,
	Cfle,
	Cflt,
	Cfne,
	Cfo,
	Cfuo,
	NCmpF,
	NCmp = NCmpI + NCmpF,
};

enum O {
	Oxxx,
#define O(op, x, y) O##op,
	#include "ops.h"
	NOp,
};

enum J {
	Jxxx,
#define JMPS(X)                                 \
	X(retw)   X(retl)   X(rets)   X(retd)   \
	X(retsb)  X(retub)  X(retsh)  X(retuh)  \
	X(retc)   X(ret0)   X(jmp)    X(jnz)    \
	X(jfieq)  X(jfine)  X(jfisge) X(jfisgt) \
	X(jfisle) X(jfislt) X(jfiuge) X(jfiugt) \
	X(jfiule) X(jfiult) X(jffeq)  X(jffge)  \
	X(jffgt)  X(jffle)  X(jfflt)  X(jffne)  \
	X(jffo)   X(jffuo)  X(hlt)    X(switch)
#define X(j) J##j,
	JMPS(X)
#undef X
	NJmp
};

enum {
	Ocmpw = Oceqw,
	Ocmpw1 = Ocultw,
	Ocmpl = Oceql,
	Ocmpl1 = Ocultl,
	Ocmps = Oceqs,
	Ocmps1 = Ocuos,
	Ocmpd = Oceqd,
	Ocmpd1 = Ocuod,
	Oalloc = Oalloc4,
	Oalloc1 = Oalloc16,
	Oflag = Oflagieq,
	Oflag1 = Oflagfuo,
	Oxsel = Oxselieq,
	Oxsel1 = Oxselfuo,
	NPubOp = Onop,
	Jjf = Jjfieq,
	Jjf1 = Jjffuo,
};

#define INRANGE(x, l, u) ((unsigned)(x) - l <= u - l) /* linear in x */
#define isstore(o) INRANGE(o, Ostoreb, Ostored)
#define isload(o) INRANGE(o, Oloadsb, Oload)
#define isvstore(o) INRANGE(o, Ovstoreb, Ovstored)
#define isvload(o) INRANGE(o, Ovloadsb, Ovload)
#define isvmem(o) (isvstore(o) || isvload(o))
#define isqop(o) INRANGE(o, Oqld, Oqdivd)   /* 128-bit SIMD (ops.h) */
#define isqarith(o) INRANGE(o, Oqaddb, Oqdivd)
#define isqsplat(o) INRANGE(o, Oqsplatb, Oqsplatd)
#define isqext(o) INRANGE(o, Oqextb, Oqextd)
#define isalloc(o) INRANGE(o, Oalloc4, Oalloc16)
#define isext(o) INRANGE(o, Oextsb, Oextuw)
#define ispar(o) INRANGE(o, Opar, Opare)
#define isarg(o) INRANGE(o, Oarg, Oargv)
#define isret(j) INRANGE(j, Jretw, Jret0)
#define isparbh(o) INRANGE(o, Oparsb, Oparuh)
#define isargbh(o) INRANGE(o, Oargsb, Oarguh)
#define isretbh(j) INRANGE(j, Jretsb, Jretuh)
#define isxsel(o) INRANGE(o, Oxsel, Oxsel1)

enum {
	Kx = -1, /* "top" class (see usecheck() and clsmerge()) */
	Kw,
	Kl,
	Ks,
	Kd
};

#define KWIDE(k) ((k)&1)
#define KBASE(k) ((k)>>1)

struct Op {
	char *name;
	short argcls[2][4];
	uint canfold:1;
	uint hasid:1;     /* op identity value? */
	uint idval:1;     /* identity value 0/1 */
	uint commutes:1;  /* commutative op? */
	uint assoc:1;     /* associative op? */
	uint idemp:1;     /* idempotent op? */
	uint cmpeqwl:1;   /* Kl/Kw cmp eq/ne? */
	uint cmplgtewl:1; /* Kl/Kw cmp lt/gt/le/ge? */
	uint eqval:1;     /* 1 for eq; 0 for ne */
	uint pinned:1;    /* GCM pinned op? */
};

struct Ins {
	uint op:30;
	uint cls:2;
	Ref to;
	Ref arg[2];
	/* Exact source type of this definition; QBE classes erase pointee types. */
	struct SigilType *sigil_ty;
	/* Expected source types of pointer-valued operands. These survive SSA
	 * renaming and let the post-optimizer verifier catch illegal rewrites. */
	struct SigilType *sigil_arg_ty[2];
	/* a load or store that may alias memory of any type (sigIL `load
	 * any` / `store any`: C's chunked struct copies, union members);
	 * --strict-aliasing never separates it from another access */
	uchar anyalias;
	/* a mul: MulContract (sigIL `mul contract`) when C lets it round once
	 * with the float add / sub it is an operand of; MulFuse (set by
	 * isel) when the emitter may print the pair as one multiply-add */
	uchar contract;
	/* a 32-bit add, sub or mul that does not overflow (sigIL `add nsw`,
	 * C's signed int). Read by nswext (idxwide.c) only, before any pass
	 * that regroups operands; meaningless after it */
	uchar nsw;
};

enum { MulContract = 1, MulFuse = 2 };

struct Phi {
	Ref to;
	short cls;
	struct SigilType *sigil_ty;
	int visit;
	uint narg;
	Ref *arg;
	Blk **blk;
	Phi *link;
};

struct Blk {
	Phi *phi;
	Ins *ins;
	uint nins;
	struct {
		short type;
		Ref arg;
	} jmp;
	Blk *s1;
	Blk *s2;
	Blk **sw;  /* Jswitch: table targets, s1 is the default */
	uint nsw;
	Blk *link;

	uint id;
	uint visit;

	Blk *idom;
	Blk *dom, *dlink;
	Blk **fron;
	uint nfron;
	int depth;

	Blk **pred;
	uint npred;
	BSet in[1], out[1], gen[1];
	int nlive[2];
	int loop;
	char *name;
};

struct Use {
	enum {
		UXXX,
		UPhi,
		UIns,
		UJmp,
	} type;
	uint bid;
	union {
		Ins *ins;
		Phi *phi;
	} u;
};

struct Sym {
	enum {
		SGlo  = 0, /* direct access */
		SThr  = 1, /* local-exec TLS */
		SExt  = 2, /* GOT/PLT access */
		SExtThr = SExt|SThr, /* initial-exec TLS */
	} type;
	uint32_t id;
};

struct Num {
	uchar n;
	uchar nl, nr;
	Ref l, r;
};

enum {
	NoAlias,
	MayAlias,
	MustAlias
};

/* A pointer derived from a known stack object with a non-constant offset.
 * Keep its allocation provenance, but do not pretend its byte offset is
 * known.  This is deliberately a sentinel rather than a new alias class:
 * the owning slot is still local/escaping according to Alias.slot->type. */
#define AliasAnyOffset INT64_MIN

struct Alias {
	enum {
		ABot = 0,
		ALoc = 1, /* stack local */
		ACon = 2,
		AEsc = 3, /* stack escaping */
		ASym = 4,
		AUnk = 6,
		AGrp = 8, /* tagged by `prov`: u.grp is the alias group */
	#define astack(t) ((t) & 1)
	} type;
	int base;
	int64_t offset;
	union {
		Sym sym;
		int grp; /* AGrp: group id (> 0) */
		struct {
			int sz; /* -1 if > NBit */
			bits m;
		} loc;
	} u;
	Alias *slot;
	uint addruse:1; /* pointer identity is observable; do not recycle slot */
};

struct Tmp {
	char *name;
	/* Exact source-level type carried by this SSA value (sigIL only). */
	struct SigilType *sigil_ty;
	Ins *def;
	Use *use;
	uint ndef, nuse;
	uint bid; /* id of a defining block */
	uint cost;
	int slot; /* -1 for unset */
	short cls;
	struct {
		int r;  /* register or -1 */
		int w;  /* weight */
		bits m; /* avoid these registers */
	} hint;
	int phi;
	Alias alias;
	enum {
		WFull,
		Wsb, /* must match Oload/Oext order */
		Wub,
		Wsh,
		Wuh,
		Wsw,
		Wuw
	} width;
	int visit;
	uint gcmbid;
	uchar unssa;   /* it has several definitions now: ssa() again renames it */
	uchar viacopy; /* a slot addrcopy reached through a chain of copies */
};

struct Con {
	enum {
		CUndef,
		CBits,
		CAddr,
	} type;
	Sym sym;
	union {
		int64_t i;
		double d;
		float s;
	} bits;
	char flt; /* 1 to print as s, 2 to print as d */
};

typedef struct Addr Addr;

struct Addr { /* amd64 addressing */
	Con offset;
	Ref base;
	Ref index;
	int scale;
};

struct Lnk {
	char export;
	char weak;     /* sigIL `weak func`: global, and the linker keeps one;
	                * 2: `weak @name`, another definition may replace it */
	char thread;
	char common;
	int align;
	char *sec;
	char *secf;
};

/* how a sigIL file is parsed: the parser stamps it on each Fn it makes
 * (Fn.pmode), so the passes and the inliner read it from there */
typedef enum {
	PM_Normal,  /* this module's own text (and QBE IL) */
	PM_Avail,   /* --avail input: another module's bodies, inline-only */
	PM_Replay,  /* a deferred function parsed again (inl_flush) */
} ParseMode;

/* where a parser hands what it read: the driver (main.c) embeds a Sink
 * as its first member, so the callbacks reach its state through it */
typedef struct Sink Sink;
struct Sink {
	void (*dbgfile)(Sink *, char *);
	void (*data)(Sink *, Dat *);
	void (*func)(Sink *, Fn *);
};

/* one sigIL compilation's parser state (parse_sigil.c, sigil_unit_new) */
typedef struct SigilUnit SigilUnit;

struct Fn {
	Blk *start;
	Tmp *tmp;
	Con *con;
	Mem *mem;
	int ntmp;
	int ncon;
	int nmem;
	uint nblk;
	int retty; /* index in typ[], -1 if no aggregate return */
	Ref retr;
	Blk **rpo;
	bits reg;
	int slot;
	int salign;
	char vararg;
	char vanofp; /* arm64: no float va_arg, va_list kept: q0-q7 not saved */
	char dynalloc;
	char leaf;
	char *name;
	int srcline; /* the sigIL line of its header, for Zork reports (Z10) */
	ParseMode pmode; /* how the text it came from was parsed */
	Lnk lnk;
	struct DwarfFn *dbg; /* -g: recorded source vars for DWARF (D3) */
	/* 128-bit spill slots (spill.c): vslot[s] is 1 when slot s holds a
	 * whole SIMD register; emitters move those with 16-byte forms */
	char *vslot; /* 0, or the register's size in 16 bytes (1 xmm, 2 ymm) */
	int nvslot;
	char ymm;    /* uses 32-byte vectors (amd64 AVX2): FP moves go whole */
};

struct Typ {
	char *name;
	char isdark;
	char isunion;
	char calign; /* log2 of C's alignment, if 16 or more (align stops at 3) */
	int align;
	uint64_t size;
	uint nunion;
	struct Field {
		enum {
			FEnd,
			Fb,
			Fh,
			Fw,
			Fl,
			Fs,
			Fd,
			Fq, /* IEEE binary128 (C long double on arm64, rv64), or a
			     * 16-byte vector: one SIMD register on amd64, arm64 */
			FPad,
			FTyp,
		} type;
		uint len; /* or index in typ[] for FTyp */
	} (*fields)[NField+1];
};

struct Dat {
	enum {
		DStart,
		DEnd,
		DB,
		DH,
		DW,
		DL,
		DO, /* 16-byte quad-word (i128/u128, book 28.1.1) */
		DZ
	} type;
	char *name;
	Lnk *lnk;
	union {
		int64_t num;
		double fltd;
		float flts;
		char *str;
		struct {
			char *name;
			int64_t off;
		} ref;
	} u;
	char isref;
	char isstr;
};

/* main.c */
extern Target T;
extern char debug['Z'+1];
extern int picflag;   /* --pic: position-independent (GOT for symbols defined elsewhere) */
extern int smallimage; /* --small-image: arm64 data addresses with one adr (±1 MiB) */
/* --object straight into the built-in assembler (main.c): the As the
 * backend may hand parsed statements to, after emit_sync() has delivered
 * the text written before them; 0 when output goes through text */
typedef struct EmitStream {
	void *as;           /* the built-in assembler's handle (as_open) */
	FILE *f;            /* the stream the emitters write its text to */
	char *carry;        /* the unfinished last line */
	size_t ncarry, ccarry;
} EmitStream;
extern EmitStream *emit_as; /* 0: no --object stream */
void emit_sync(void);
extern int fsections; /* -F: one .text.<name> section per function (linker placement) */
extern int gflag;
/* inline.c */
extern int inl_noinline;
int inl_defer(Fn *);        /* 1: emit it at the end of the file, if used */
void inl_unref(char *);
void inl_flush(SigilUnit *, char *, Sink *);
void inl_write(char *, int); /* --inl-out (1: write it empty) */
void inl_capture(Fn *);
int inl_apply(Fn *);
FILE *inl_reorder(FILE *, ParseMode); /* sigIL text, callees first */
void inl_reorder_done(void);
char *inl_reorder_take(FILE *, size_t *);
int inl_mapline(int);      /* reordered line -> original line */
int inl_orig_before(char *, char *, int);   /* -g: emit DWARF info (29.6, D3) */
extern int optlevel;
int inlist(char *, char *);
/* tv.c: SIGIL_VALIDATE translation validation */
int tv_enabled(void);
void tv_data(Dat *); /* tvdata.c */
Fn *inl_fn(Fn *, Ref); /* inline.c: a kept body, for tv and consteval */
int consteval(Fn *); /* consteval.c */
Fn *tv_begin(Fn *);
int tv_end(char *, Fn *, Fn *);
int tv_end_inline(Fn *, Fn *);
int tv_end_nossa(char *, Fn *, Fn *);
int tv_end_struct(char *, Fn *, Fn *);
void tv_report(void);
int skip(char *); /* -O0/-O1/-O2: opt-pass gating + peepholes (29.12) */

/* util.c */
extern char *sigil_input; /* the file being compiled, for Zork reports */
extern char *sigil_curfn; /* the function being compiled, or 0 (Zork reports, Z10) */
extern int sigil_curfn_line; /* its sigIL header line */
extern char *sigil_cmdline; /* how sigil was run: an internal error's repro */
extern int sigil_parsing; /* a function body is being read (parse_sigil.c) */
void srcpos_where(char **, int *, int *);
typedef enum {
	PHeap, /* free() necessary */
	PFn, /* discarded after processing the function */
} Pool;

extern Typ *typ;
extern uint ntyp;
extern Ins insb[NIns], *curi;

/* sigIL backend error codes (book Chapter 29.14) */
enum {
	CUnsupportedOp = 80, /* C080 */
	CAllocFail     = 81, /* C081 */
	CFrameTooBig   = 82, /* C082 */
	CUnalignedMem  = 83, /* C083 */
	CDynAlloca     = 84, /* C084 */
	CUnknownSyscall = 85, /* C085 */
};

/* sigIL SSA verifier diagnostics (book 28.7, S070-S075) */
enum {
	SDomViolation   = 70, /* S070 use before def in the dominance tree */
	STypeMismatch   = 71, /* S071 operand type mismatch */
	SNoTerminator   = 72, /* S072 block missing terminator */
	SPhiIncomplete  = 73, /* S073 phi node missing a predecessor */
	SLdStType       = 74, /* S074 load/store type mismatch */
	SChkNonPtr      = 75, /* S075 chk on a non-pointer */
	SUndefTemp      = 76, /* S076 use of an undefined temporary */
	SDupBlock       = 77, /* S077 block label defined more than once */
	SRetMismatch    = 78, /* S078 ret type differs from the declared return type */
	SDupSymbol      = 79, /* S079 top-level symbol defined more than once */
};

uint32_t hash(char *);
/* sigcc: glibc's sys/cdefs.h drops __attribute__ for it; _Noreturn is
 * its spelling (C11, so not for -std=c99 compilers) */
#ifdef __sigcc__
# define SIGIL_NORETURN _Noreturn
#else
# define SIGIL_NORETURN
#endif
SIGIL_NORETURN void die_(char *, char *, ...) __attribute__((noreturn));
SIGIL_NORETURN void codeerr(int, char *, ...) __attribute__((noreturn));
SIGIL_NORETURN void verr(int, char *, ...) __attribute__((noreturn));
void verify_pre(Fn *);
void verify(Fn *);
void verify_sigil_ssa(Fn *);
void *emalloc(size_t);
void *alloc(size_t);
void freeall(void);
void *vnew(ulong, size_t, Pool);
void vfree(void *);
void vgrow(void *, ulong);
void addins(Ins **, uint *, Ins *);
void addbins(Ins **, uint *, Blk *);
char *strf(Pool, char *, ...);
uint32_t intern(char *);
char *str(uint32_t);
int argcls(Ins *, int);
int isaddrarg(Ins *, int);
int isreg(Ref);
int iscmp(int, int *, int *);
void igroup(Blk *, Ins *, Ins **, Ins **);
void emit(int, int, Ref, Ref, Ref);
void selswitch(Blk *, Fn *);
void emiti(Ins);
void idup(Blk *, Ins *, ulong);
Ins *icpy(Ins *, Ins *, ulong);
int cmpop(int);
int clsmerge(short *, short);
int phicls(int, Tmp *);
uint phiargn(Phi *, Blk *);
Ref phiarg(Phi *, Blk *);
Ref newtmp(char *, int, Fn *);
void fastalloc_slots(Fn *, void (*)(Fn *, Ins *, int64_t));
void chuse(Ref, int, Fn *);
int symeq(Sym, Sym);
Ref newcon(Con *, Fn *);
Ref getcon(int64_t, Fn *);
extern int legal64;
extern int avx2; /* --avx2: amd64 may use AVX2 (32-byte vectors) */
extern int reassoc; /* --reassoc: float reductions may be reordered */
void legalize64(Fn *);
int devolatile(Fn *);
int addcon(Con *, Con *, int);
int isconbits(Fn *fn, Ref r, int64_t *v);
void salloc(Ref, Ref, Fn *);
void dumpts(BSet *, Tmp *, FILE *);
void runmatch(uchar *, Num *, Ref, Ref *);
void bsinit(BSet *, uint);
void bszero(BSet *);
uint bscount(BSet *);
void bsset(BSet *, uint);
void bsclr(BSet *, uint);
void bscopy(BSet *, BSet *);
void bsunion(BSet *, BSet *);
void bsinter(BSet *, BSet *);
void bsdiff(BSet *, BSet *);
int bsequal(BSet *, BSet *);
int bsiter(BSet *, int *);

static inline int
bshas(BSet *bs, uint elt)
{
	assert(elt < bs->nt * NBit);
	return (bs->t[elt/NBit] & BIT(elt%NBit)) != 0;
}

/* parse.c */
extern Op optab[NOp];
void parse(FILE *, char *, Sink *);
void printfn(Fn *, FILE *);
void printref(Ref, Fn *, FILE *);
SIGIL_NORETURN void err(char *, ...) __attribute__((noreturn));

/* abi.c */
typedef struct Insl Insl;
typedef struct AbiHooks AbiHooks;

struct Insl {
	Ins i;
	Insl *link;
};

/* per-target hooks of the shared abi1 driver (abi.c). Each sel*
 * emits backward at curi; state that spans hooks (the parameter
 * area for vastart, a pending callhi) is kept by the target. */
struct AbiHooks {
	/* lower the par group [i0,i1) of the start block */
	void (*selpar)(Fn *, Ins *i0, Ins *i1);
	/* optional: after the lowered params are in place */
	void (*parsdone)(Fn *);
	/* optional: before lowering a block */
	void (*blkstart)(Fn *, Blk *);
	/* lower the block's return jump */
	void (*selret)(Blk *, Fn *);
	/* lower the arg group [i0,i1) and the call i1; instructions
	 * queued on *ilp go at the start of the function */
	void (*selcall)(Fn *, Ins *i0, Ins *i1, Insl **ilp);
	/* lower the sysarg group [i0,i1) and the syscall i1 */
	void (*selsys)(Fn *, Ins *i0, Ins *i1);
	/* optional: lower any other op; 0 keeps it unchanged */
	int (*selins)(Fn *, Blk *, Ins *);
};

void elimsb(Fn *);
void abilower(Fn *, AbiHooks *);
void selsysregs(Ins *, Ins *, int [7], int, int);

/* cfg.c */
Blk *newblk(void);
/* successor k of b: s1, s2, then the Jswitch table (any may be null) */
#define NSUCC(b) (2 + (b)->nsw)
#define SUCCP(b, k) ((k) == 0 ? &(b)->s1 : (k) == 1 ? &(b)->s2 : &(b)->sw[(k)-2])
#define SUCC(b, k) (*SUCCP(b, k))
void fillpreds(Fn *);
void fillcfg(Fn *);
void filldom(Fn *);
int sdom(Blk *, Blk *);
int dom(Blk *, Blk *);
void fillfron(Fn *);
void loopiter(Fn *, void (*)(Blk *, Blk *));
void filldepth(Fn *);
Blk *lca(Blk *, Blk *);
void fillloop(Fn *);
void simpljmp(Fn *);
void rotloops(Fn *);
int reaches(Fn *, Blk *, Blk *);
int reachesnotvia(Fn *, Blk *, Blk *, Blk *);
int ifgraph(Blk *, Blk **, Blk **, Blk **);
void simplcfg(Fn *);

/* mem.c */
void promote(Fn *);
int castmem(Fn *);

/* jthread.c */
void jthread(Fn *);
int threadable(Fn *);
void latetidy(Fn *);
extern int sroa_abi; /* sroa.c */
void untype(Fn *);

void coalesce(Fn *);

/* alias.c */
void fillalias(Fn *);
void lowerprov(Fn *);
void getalias(Alias *, Ref, Fn *);
int alias(Ref, int, int, Ref, int, int *, Fn *);
int escapes(Ref, Fn *);

/* load.c */
int loadsz(Ins *);
void qsplit(Fn *);
void addrcopy(Fn *);
int isqtmp(Tmp *);
int isvslot(Fn *, Ref);
int storesz(Ins *);
int loadopt(Fn *);

/* ssa.c */
void adduse(Tmp *, int, Blk *, ...);
void filluse(Fn *);
void ssa(Fn *);
extern int ssa_again;
void ssacheck(Fn *);

/* copy.c */
void narrowpars(Fn *fn);
Ref copyref(Fn *, Blk *, Ins *);
Ref phicopyref(Fn *, Blk *, Phi *);

/* fold.c */
int foldint(Con *, int, int, Con *, Con *);
Ref foldref(Fn *, Ins *);

/* gvn.c */
extern Ref con01[2];  /* 0 and 1 */
int zeroval(Fn *, Blk *, Ref, int, int *);
void gvn(Fn *);

/* ovflin.c */
void ovflin_fill(Fn *);
void ovflin_free(void);
int ovflin_sum(Fn *, Ref, Ref, Ref, int, int);
int ovflin_diff(Ref, Ref, int, int64_t *);

/* egraph.c */
void egraph(Fn *);
int eg_smt(char *);
int eg_selftest(void);
void replaceuses(Fn *, Ref, Ref);

/* range.c */
void ranges(Fn *);
void rangejmp(Fn *);
void remtests(Fn *);

/* linrec.c */
int linrec(Fn *);

/* loopvec.c */
int loopvec(Fn *);

/* gcm.c */
int pinned(Ins *);
void gcm(Fn *);
void latestep(Fn *);

/* ifopt.c */
void ifconvert(Fn *fn);

/* simpl.c */
void simpl(Fn *);
void blitloop(Fn *); /* simpl_mem.c */
void memcall(Fn *);
void mathcall(Fn *);
void combine(Fn *, int);

/* live.c */
void liveon(BSet *, Blk *, Blk *);
void filllive(Fn *);
void livesome(Fn *);

/* spill.c */
void fillcost(Fn *);
void spill(Fn *);
void remat(Fn *);
void phisimpl(Fn *, int);
void licm(Fn *);
int first_test(Fn *, Blk *, int, Ref, Ref);
int loopdel(Fn *);
/* unroll.c */
int unroll(Fn *);
/* slp.c */
int slp(Fn *);

/* idxwide.c */
void nswext(Fn *);
int idxgroup(Fn *);
void sweepaddr(Fn *);
int loopfwd(Fn *);
int argslot_ok(Fn *, Ref, int64_t); /* argslot.c */
int heapdel(Fn *);
void ro_note(Fn *);
void licm_rocalls(Fn *);
int sroa(Fn *);
Blk *shrinkwrap(Fn *, int *, int (*)(Blk *, void *), void *);
extern int strict_aliasing;
int acctype(Ins *);

/* rega.c */
void rega(Fn *);
void regcprop(Fn *);

/* emit.c */
void emitfnlnk(char *, Lnk *, FILE *);
void emitdat(Dat *, FILE *);
void datsize_note(Dat *);
int64_t datsize(uint32_t);
void emitdbgfile(char *, FILE *);
void emitdbgloc(uint, uint, FILE *);

/* a target's instruction templates: the first entry whose op matches
 * and whose cls is the instruction's, Ki (any integer) or Ka (any) */
enum {
	Ki = -1, /* matches Kw and Kl */
	Ka = -2, /* matches all classes */
};

typedef struct Omap Omap;
typedef struct EmitHooks EmitHooks;

struct Omap {
	short op;
	short cls;
	char *fmt;
};

/* per-target hooks of the shared instruction emitter (emit.c); e is
 * the target's own emit state */
struct EmitHooks {
	Omap *omap;       /* ends with { NOp } */
	char *syscall;    /* the register-implicit syscall instruction */
	/* expand an omap template */
	void (*emitf)(char *, Ins *, void *e);
	/* the target's special cases: 1 when it emitted i, 0 when i still
	 * goes through the common ops and omap */
	int (*selins)(Ins *, void *e);
	short *first, *next;  /* omap index by op, built on first use */
};

char *omapfind(EmitHooks *, Ins *);
void emitinsn(Ins *, EmitHooks *, void *e, FILE *);
Con *callcon(Fn *, Ref);
void copyslot(Ins *, Ref, EmitHooks *, void *, FILE *);
void swtable(Blk *, uint, char *, char *, FILE *);
uint emitdbgcur(void);
/* an Odbgloc column may carry a GAS file number: col | number << 20 (29.3.1) */
#define DBG_FILE_SHIFT 20
#define DBG_COL1(dbg, file) (1u | (uint)(dbg)->file << DBG_FILE_SHIFT)
int stashbits(bits, int);
void elf_emitfnfin(char *, FILE *);
void elf_emitfin(FILE *);
void macho_emitfin(FILE *);
void pe_emitfin(FILE *);

#endif /* ALL_H */

/* main.c: the no-libc _start sets up thread-local storage through the
 * runtime's __sigma_tls_init (defined in this compilation) */
extern int start_tls;
int sigil_defines(SigilUnit *, char *);
