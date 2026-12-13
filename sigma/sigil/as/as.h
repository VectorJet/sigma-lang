/*
 * sigil's built-in assembler.
 *
 * The backends keep writing GAS-syntax text (emitfn, emitfin, the symbol
 * table, ...). With --object that text is captured in memory and handed to
 * this assembler, which encodes it and writes an ELF ET_REL through objelf.
 * Only the dialect sigil's own emitters produce has to be understood; an
 * unrecognised line is a hard error, never silently skipped.
 *
 * The core (as.c) owns: lexing, labels (including GAS numeric labels),
 * sections, symbols, data directives, expressions, alignment, layout and
 * relaxation passes, and turning resolved fixups into relocations. A target
 * (as_<arch>.c) owns instruction encoding and relocation selection.
 */
#ifndef SIGIL_AS_H
#define SIGIL_AS_H

#include <stddef.h>
#include <stdint.h>
#include "../objelf.h"

typedef struct As As;
typedef struct AsSym AsSym;
typedef struct AsSec AsSec;
typedef struct AsStmt AsStmt;
typedef struct AsArch AsArch;

enum { AS_SEC_UNDEF = -1, AS_SEC_ABS = -2, AS_SEC_COMMON = -3 };

struct AsSym {
	char *name;
	int sec;           /* index into As.secs, or AS_SEC_* */
	uint64_t off;
	uint8_t defined, bind, type, other;
	uint8_t used;      /* referenced by a relocation: needs an ELF symbol */
	uint8_t sizeset;
	uint8_t flushed;   /* placed by a flushed chunk: final in every pass */
	/* when a whole-file layout first names it: 0 in pass 0, 1 in a later
	 * layout pass, 2 in the final pass or after; seq orders within one
	 * (the symbol table's order, the same with as_flush as without) */
	uint8_t phase;
	uint32_t seq;
	char *sizeexpr;    /* .size operand, evaluated after layout */
	uint64_t size;
	uint64_t align;    /* .comm alignment */
	uint32_t elfid;
	int lastpass;      /* layout pass that last placed this label */
	int region;        /* alignment region it was placed in */
	uint64_t fragoff;  /* offset in its GAS fragment (RISC-V relaxation) */
	AsSym *hnext;
};

typedef struct AsBuf {
	uint8_t *p;
	size_t n, cap;
} AsBuf;

/* A value: add - sub + off. Unresolved until both symbols are placed. */
typedef struct AsVal {
	AsSym *add, *sub;
	int64_t off;
} AsVal;

typedef struct AsFix {  /* 40 bytes: a big -g module has millions */
	AsVal v;
	uint32_t off;    /* offset of the instruction/datum in sec */
	int sec;
	int kind;        /* target-specific */
	int line;
} AsFix;

struct AsSec {
	char *name;
	uint32_t type;
	uint64_t flags, align, entsize;
	AsBuf data;
	uint64_t size;   /* layout size (pass-local) */
	AsFix *fix;
	size_t nfix, cfix;
	uint32_t elfid, secsym;
	int region;      /* alignment directives seen this pass */
	int mapstate;
	int frag;        /* GAS fragment number, for DWARF on RISC-V */
	/* GAS's fragments as its frag obstack makes them (as_gas_*), for
	 * matching RISC-V branch relaxation: where the current one starts,
	 * and the obstack chunk's used bytes and capacity (pass-local) */
	uint64_t fragaddr;
	uint32_t obused, obcap;
	uint64_t rawsize; /* size before the end-of-section code padding */
	uint8_t intch;   /* in As.tch */
	uint8_t given;   /* data.p is objelf's now (write_object): not freed */
	/* where a pass starts this section: zero, or where the statements
	 * flushed so far left it (as_flush) */
	struct {
		uint64_t size, fragaddr;
		size_t datan, nfix;
		int region, mapstate, frag;
		uint32_t obused, obcap;
	} base;
	char *group;     /* section group signature ("G" flag), or 0 */
	uint8_t comdat;
	uint32_t groupid;
};

/* A build attribute (.ARM.attributes / .riscv.attributes, tag order). */
typedef struct AsAttr {
	unsigned tag;
	uint8_t isstr;
	uint64_t ival;
	char *sval;
} AsAttr;

typedef struct AsLcomm {
	AsSym *sym;
	uint64_t size, align;
} AsLcomm;

enum { AS_LABEL, AS_DIR, AS_INSN, AS_RAW };

/* fixups an encoding asked for, offsets relative to its first byte */
typedef struct AsCap {
	int n, over;
	struct { int kind; uint32_t off; AsVal v; } f[4];
} AsCap;

struct AsStmt {
	uint8_t kind;
	uint8_t fixed;   /* size cannot change between passes */
	uint8_t relax;   /* target relaxation state (monotonic but on RISC-V) */
	uint8_t varfrag; /* GAS would end a fragment after this (RISC-V branch) */
	uint8_t eager;   /* encoded when it was built: aux is the target's record */
	uint8_t ownstr;  /* op and args are its own copies (parse_text) */
	int line;
	int sec;         /* section the statement lands in */
	char *op;        /* label name, directive (with dot), or mnemonic */
	char *args;      /* operand text, trimmed; "" if none */
	uint32_t size;   /* size in the last layout pass */
	uint64_t addr;   /* offset within sec in the last layout pass */
	void *aux;       /* target-private parsed operands */
	uint8_t *raw;    /* AS_RAW: the bytes */
};

struct AsArch {
	const char *name;
	ObjELFTarget (*target)(void);
	int wordsize;          /* bytes in .word */
	int alignpow2;         /* .align takes a power of two */
	uint8_t elfclass64;
	uint8_t chunked;       /* as_flush may lay out a chunk at a time */
	/* Encode s into out at the current pc. final=0: layout pass (bytes
	 * may be garbage but the size must be exact); final=1: emission pass,
	 * record fixups with as_fix. Return nonzero after as_err. */
	int (*insn)(As *, AsStmt *, AsBuf *out, int final);
	/* Target directive: return 1 if handled, 0 if not ours. */
	int (*directive)(As *, AsStmt *, AsBuf *out, int final);
	/* Resolve one fixup into bytes and/or a relocation. */
	int (*fixup)(As *, AsSec *, AsFix *);
	/* Data relocation for .byte/.short/.int/.quad of an expression;
	 * pcrel when the value is sym - (label in this section). */
	int (*datareloc)(int size, int pcrel);
	/* Data relocation for a symbol difference: some targets keep it as a
	 * relocation pair instead of folding it to a constant. Returns
	 * nonzero after as_err; when set, differences never fold. */
	int (*diffreloc)(As *, AsSec *, uint64_t off, int size, AsVal *);
	/* Fill n bytes of code-alignment padding at offset off. */
	void (*codepad)(As *, AsBuf *out, uint64_t off, uint64_t n);
	/* Round a code section's size up to its alignment at the end: GAS
	 * does this for RISC-V, where a leading .balign pads the section. */
	int coderound;
	/* Called once before each pass, and at section start. */
	void (*begin)(As *, int final);
	void (*flushed)(As *);  /* as_flush laid a chunk out: keep its state */
	void (*finish)(As *);
	int lpool;             /* uses literal pools (arm32) */
	/* Build attributes: section name, type and vendor; attributes() runs
	 * after the last pass (before finish) to add the defaults GAS would
	 * record; attrstr says whether a tag takes a string value. */
	const char *attrsec, *attrvendor;
	void (*attributes)(As *);
	int (*attrstr)(unsigned tag);
	unsigned attrfirst;    /* tag written before the others (ARM 67) */
	/* DWARF: register numbers for .cfi_*, CIE parameters and the
	 * initial CFA rule (cfa = cfi_sp + cfi_cfa_off; ra saved at
	 * cfa + cfi_ra_off unless 0), .debug_line minimum instruction
	 * length, and RISC-V's linker-relaxation encodings. */
	int (*dwarfreg)(const char *name);
	int cfi_code_align, cfi_data_align, cfi_ra, cfi_sp, cfi_cfa_off;
	int cfi_ra_off;
	uint8_t cfi_version, line_min_insn, dwarf_linkrelax, ehwrite;
	uint8_t insnalign;     /* instructions are aligned to this (AArch64) */
	/* the insn hook reports GAS's fragments itself (as_gas_*), so an
	 * instruction is encoded again in every pass */
	uint8_t gasfrags;
};

struct As {
	const AsArch *arch;
	ObjELF *obj;
	AsSec *secs;
	int nsec, csec;
	int cursec;
	AsStmt *st;
	size_t nst, cst;
	AsSym **htab;
	size_t hcap, nsym;
	AsSym **syms;
	size_t csyms;
	int pass, final, changed;
	uint8_t intel_syntax; /* target-selected x86 Intel operand syntax */
	int64_t stretch;   /* growth of this section so far in this pass */
	AsStmt *curst;
	const char *file;
	int errors;
	/* as_fix into cap instead of the section (an encoding made before
	 * layout); quiet: as_err only counts into quieterr, prints nothing */
	struct AsCap *cap;
	int quiet, quieterr;
	/* as_flush: statements are laid out and dropped a chunk at a time
	 * while every chunk so far could be; noflush once one could not */
	int noflush, flushing;
	int bcursec;       /* the section a pass starts in */
	long undefread;    /* reads of an undefined symbol's value this pass */
	uint32_t symseq;
	int *tch, ntch, ctch; /* sections the chunk being flushed touched */
	void *archstate;
	int secstack[32];  /* .pushsection */
	int nsecstack, prevsec;
	AsLcomm *lcomm;    /* .lcomm requests of this pass */
	size_t nlcomm, clcomm;
	AsAttr *attr;      /* build attributes, sorted by tag */
	size_t nattr, cattr;
	void *dwarf;       /* as_dwarf.c state */
	/* a target's parse of an instruction by its text (as_memo_*) */
	char **memo_k;
	void **memo_v;
	size_t memo_cap, memo_n;
	int pline, pincomment; /* as_text's position, across calls */
	int gasdone;       /* this statement reported its GAS fragments */
};

/* entry point: assemble text into obj; returns 0 on success */
int as_assemble(const AsArch *, const char *text, size_t len,
	const char *file, ObjELF *obj);

/* the same as a stream, for a backend that hands over its statements as
 * it makes them: as_open, any mix of the rest in program order, as_close
 * (which assembles, writes obj and frees the As) */
As *as_open(const AsArch *, const char *file, ObjELF *obj);
int as_text(As *, const char *text, size_t len);   /* whole lines */
/* an instruction the target parsed itself: aux as its insn hook expects */
int as_insn(As *, const char *op, void *aux);
int as_raw(As *, const void *bytes, size_t n);     /* data bytes, here */
int as_close(As *);

/* helpers for targets */
/* a target's parsed form of the instruction `op args`, shared by every
 * statement with that text in this assembly (0: none yet) */
void *as_memo_get(As *, const char *op, const char *args);
void as_memo_put(As *, const char *op, const char *args, void *parsed);
int as_err(As *, const char *fmt, ...);
/* GAS's frag obstack in the current section, at address `at` (where the
 * next byte goes): frag_more(n); frag_var(max) of a relaxable item that
 * ends at `end`; frag_wane+frag_new(0). See as.c. */
void as_gas_more(As *, size_t n, uint64_t at);
void as_gas_var(As *, size_t max, uint64_t at, uint64_t end);
void as_gas_new(As *, uint64_t at);
AsSym *as_sym(As *, const char *name);       /* create on demand */
AsSym *as_symn(As *, const char *name, size_t n);
const char *as_expr(As *, const char *p, AsVal *v); /* parse; returns end or 0 */
int as_expr_all(As *, const char *p, AsVal *v);      /* whole string */
int as_const(As *, AsVal *v, int64_t *out);          /* resolves to number? */
/* resolve v relative to the current fix position (sec, off): returns 1 if
 * v is add-only with add defined in sec, filling *delta = addr - pc */
int as_pcrel_local(As *, AsVal *v, int sec, uint64_t pc, int64_t *delta);
int as_sym_local(AsSym *);
/* GAS: a symbol a TLS relocation refers to is STT_TLS */
static inline void
tls_sym(AsSym *s)
{
	if (s && s->type == 0 /* STT_NOTYPE */)
		s->type = 6;
}  /* binds locally (not global/weak) */
uint64_t as_pc(As *);       /* offset of the current statement */
/* best estimate of a label's offset in this pass, for relaxation: labels
 * not yet placed this pass move by the growth seen so far (GAS's
 * "stretch") unless an alignment directive lies between, which may absorb
 * it. Returns 0 when the estimate is unusable and the relaxation state
 * should be left alone this pass. */
extern long as_undefreads;
void as_flush_point(As *);
void as_dwarf_free(As *);
int as_label_addr(As *, AsSym *, int64_t *addr);
void as_fix(As *, AsBuf *out, int kind, AsVal *v); /* at out->n */
int as_reloc(As *, AsSec *, uint64_t off, uint32_t type, AsSym *, int64_t addend,
	int64_t *inplace);  /* inplace: receives addend adjustment for REL */
void as_b8(AsBuf *, uint8_t);
void as_b16(AsBuf *, uint16_t);
void as_b32(AsBuf *, uint32_t);
void as_bytes(AsBuf *, const void *, size_t);
uint32_t as_rd32(const uint8_t *);
void as_wr32(uint8_t *, uint32_t);
char *as_dupn(const char *, size_t);
const char *as_skipws(const char *);
int as_ident_start(int c);
int as_ident_char(int c);
/* DWARF (as_dwarf.c): .file/.loc/.cfi_* directives (1 handled, -1
 * error, 0 not ours); a hook before each instruction of the final pass;
 * building .debug_line/.eh_frame after it; their relocations once ELF
 * section indexes exist */
int as_dwarf_directive(As *, AsStmt *);
void as_dwarf_insn(As *);
int as_dwarf_build(As *);
int as_dwarf_relocs(As *);

/* build attributes: set (replace) one tag */
void as_attr_int(As *, unsigned tag, uint64_t v);
void as_attr_str(As *, unsigned tag, const char *v);
AsAttr *as_attr_get(As *, unsigned tag);
/* parse a string operand ("..." with C escapes); returns malloc'd text */
char *as_string_arg(As *, const char *s);
/* split "a, b, [c, d], e" into top-level operands; returns count */
int as_split(char *s, char **out, int max);

extern const AsArch as_amd64, as_arm64, as_rv64, as_arm32;

/* the assembler for a sigil target name, or 0 (Mach-O targets) */
const AsArch *as_arch_for(const char *target);

#endif
