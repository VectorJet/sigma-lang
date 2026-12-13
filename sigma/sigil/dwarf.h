#ifndef DWARF_H
#define DWARF_H

#include <stdio.h>

/* DWARF debug-info emission (book 26.2, 29.6, decision D3).
 *
 * `.debug_line` comes from the existing -g .file/.loc path; this module
 * adds `.debug_info` (compile unit, subprogram, formal_parameter and
 * variable DIEs with locations, plus base/pointer/structure type DIEs),
 * `.debug_abbrev` and `.debug_str`.  Everything is hand-rolled as GAS
 * directives so no external tools are needed.
 *
 * DIEs are collected in memory during parsing/emission and flushed by
 * dwarf_finish() after the last function, so the .debug_info unit header
 * (which must precede its children) can reference types and strings whose
 * offsets are only known once everything is recorded.  Type refs use GAS
 * labels (.LdwtN), so no patching is required.
 */

/* DWARF constants we need (DWARF4/5, 64-bit ELF) */
enum {
	DW_TAG_compile_unit        = 0x11,
	DW_TAG_subprogram          = 0x2e,
	DW_TAG_formal_parameter    = 0x05,
	DW_TAG_variable            = 0x34,
	DW_TAG_base_type           = 0x24,
	DW_TAG_pointer_type        = 0x0f,
	DW_TAG_structure_type      = 0x13,
	DW_TAG_member              = 0x0d,

	DW_AT_name                 = 0x03,
	DW_AT_stmt_list            = 0x10,
	DW_AT_low_pc               = 0x11,
	DW_AT_high_pc              = 0x12,
	DW_AT_language             = 0x13,
	DW_AT_comp_dir             = 0x1b,
	DW_AT_producer             = 0x25,
	DW_AT_frame_base           = 0x40,
	DW_AT_location             = 0x02,
	DW_AT_type                 = 0x49,
	DW_AT_encoding             = 0x3e,
	DW_AT_byte_size            = 0x0b,
	DW_AT_data_member_location = 0x38,
	DW_AT_external            = 0x3f,

	DW_FORM_addr               = 0x01,
	DW_FORM_data1              = 0x0b,
	DW_FORM_data2              = 0x05,
	DW_FORM_data4              = 0x06,
	DW_FORM_data8              = 0x07,
	DW_FORM_strp               = 0x0e,
	DW_FORM_ref4               = 0x13,
	DW_FORM_exprloc            = 0x18,
	DW_FORM_sec_offset         = 0x17,
	DW_FORM_flag              = 0x0c,

	DW_OP_addr                 = 0x03,
	DW_OP_fbreg                = 0x91,
	DW_OP_breg0                = 0x70,
	DW_OP_reg0                 = 0x50,
	DW_OP_regx                 = 0x90,
	/* .debug_loclists (DWARF5) entry kinds */
	DW_LLE_end_of_list         = 0x00,
	DW_LLE_start_end           = 0x07,

	DW_ATE_boolean             = 0x02,
	DW_ATE_float               = 0x04,
	DW_ATE_signed              = 0x05,
	DW_ATE_unsigned            = 0x07,

	DW_LANG_C11                = 0x1d,
};

/* One source variable (param or local) of a function */
typedef struct DwarfVar {
	const char *name;
	int is_param;
	int ttype;   /* type id (index into dwarf.c's type table) */
	int slot;    /* spill slot index, -1 if none */
	int64_t off; /* frame-relative offset, computed by the target hook */
	/* register-resident location: one (block, DWARF reg) per entry,
	 * filled from the rega capture when -O1/-O2 (no force-slot) */
	struct DwarfRange *ranges;
	int nranges;
} DwarfVar;

/* per-block register assignment of a named temp, captured in rega.
 * blk is the block pointer (ids are reassigned after rega by the final
 * fillrpo, so emission resolves rec->blk->id). */
typedef struct DwarfRange {
	int blk; /* block id (kept for sorting; see DwarfRegRec) */
	int reg; /* DWARF register number */
} DwarfRange;

/* raw capture record: (block, temp index, internal register) */
typedef struct DwarfRegRec {
	struct Blk *blk;
	int t;
	int reg; /* internal reg number; translated per target in emitdwarf */
	int blkid; /* resolved current block id (set at emission) */
} DwarfRegRec;

/* Per-function debug info, attached to Fn as fn->dbg */
typedef struct DwarfFn {
	const char *name;
	int line;
	int lastline; /* last statement line (epilogue .loc, like GCC) */
	unsigned file;     /* GAS file number of line, 0 = the current one */
	unsigned lastfile; /* and of lastline */
	int fbreg;   /* DWARF frame-base register (set by the target hook) */
	DwarfVar *vars;
	int nvars, cvar;
	DwarfRegRec *regs;   /* rega capture: named temp -> per-block reg */
	int nregs, cregs;
	int lblbase;  /* id0 base of this function's block labels */
	char *lblpfx; /* block label prefix, e.g. ".Lbb" (set per target) */
	int nblk;     /* function block count (loclist end labels) */
	int (*regdw)(int); /* internal reg -> DWARF reg number (per target) */
} DwarfFn;

/* A member of a structure type DIE */
typedef struct DwarfMember {
	const char *name;  /* may be NULL */
	int ttype;
	int off;
} DwarfMember;

void dwarf_init(void);                     /* once, before parsing */
void dwarf_set_cu_name(const char *path);  /* DW_AT_name of the CU */
int dw_base(const char *name, int enc, int sz);   /* -> type id */
int dw_ptr(int pointee);                   /* pointee type id, or -1 */
int dw_struct(const char *name, int size, int nm, DwarfMember *m);
int dw_cls_base(int cls);                  /* Kw/Kl/Ks/Kd -> base type id */
DwarfFn *dwarf_fn_new(const char *name, int line);
void dwarf_fn_var(DwarfFn *fn, const char *name, int is_param, int ttype);
/* -g: record a `data` store as a global DW_TAG_variable DIE with a
 * DW_OP_addr location (sym, resolved by the assembler at link time). */
void dwarf_global(const char *name, int ttype);
/* Does temp name tname belong to source variable vname?  ssa() renames
 * redefined temps to "<name>.<n>", so a trailing ".<digits>" version
 * suffix is stripped before comparing. */
int dwarf_same_var(const char *tname, const char *vname);
/* rega.c: record that named temp t is in register reg in block blk.
 * replace=1 overwrites an existing record for (blk, t) (definition
 * sites), replace=0 only adds when absent (live-in walk). */
void dwarf_reg_rec(DwarfFn *fn, struct Blk *blk, int t, int reg, int replace);
/* called at the end of each target's emitfn: emits the function's end
 * label into the text stream and records the subprogram DIE */
void dwarf_subprogram(DwarfFn *dbg, Fn *fn, FILE *f);
void dwarf_set_fn(DwarfFn *dbg, Fn *fn); /* bind fn->tmp/ntmp/nblk */
void dwarf_finish(FILE *f);                /* after the last function */

#endif
