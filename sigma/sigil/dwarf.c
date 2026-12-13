#include "all.h"
#include "dwarf.h"
#include <ctype.h>
#include <stdarg.h>

#define PRODUCER "sigil (QBE-based backend, book ch. 29)"

/* address width: 4 on 32-bit targets (arm32), else 8 */
static int
dwasz(void)
{
	return T.ptrsz ? T.ptrsz : 8;
}

static const char *
dwaddr(void)
{
	return dwasz() == 4 ? ".4byte" : ".8byte";
}

static const char *cu_name, *cu_dir; /* DW_AT_name / DW_AT_comp_dir of the CU */

/* Text recorded while the functions are compiled and written out at
 * dwarf_finish: kept in an unlinked temporary file, not in memory (it
 * grows with the whole file's functions; a big module's is tens of MB) */
typedef struct Spool {
	FILE *tf;
	size_t len;
} Spool;

static void
spool_cat(Spool *sp, const char *s)
{
	size_t n = strlen(s);

	if (!sp->tf && !(sp->tf = tmpfile()))
		die("-g: cannot make a temporary file for the DWARF text");
	if (fwrite(s, 1, n, sp->tf) != n)
		die("-g: cannot write the DWARF text to a temporary file");
	sp->len += n;
}

/* sp into f, then emptied; for the built-in assembler, the section is
 * named again every so many lines: the same section, but a point where
 * it may lay the lines so far out and drop them (as_flush) */
static void
spool_out(Spool *sp, FILE *f, const char *sec)
{
	char buf[1 << 16];
	size_t r, i, from;
	int lines = 0;

	if (!sp->tf)
		return;
	rewind(sp->tf);
	if (!emit_as) {
		/* assembly text: one write, as when it was a memory buffer
		 * (the emission statistics at its end count the writes) */
		char *all = malloc(sp->len + 1);
		if (!all || fread(all, 1, sp->len, sp->tf) != sp->len)
			die("-g: cannot read the DWARF text back");
		all[sp->len] = 0;
		fputs(all, f);
		free(all);
		fclose(sp->tf);
		sp->tf = 0;
		sp->len = 0;
		return;
	}
	while ((r = fread(buf, 1, sizeof buf, sp->tf)) > 0) {
		from = 0;
		for (i = 0; emit_as && i < r; i++)
			if (buf[i] == '\n' && ++lines == 4096) {
				fwrite(buf + from, 1, i + 1 - from, f);
				fprintf(f, ".section %s\n", sec);
				from = i + 1;
				lines = 0;
			}
		fwrite(buf + from, 1, r - from, f);
	}
	fclose(sp->tf);
	sp->tf = 0;
	sp->len = 0;
}

/* second spool: .debug_loclists entries (register-resident temps, D3) */
static Spool lcl;

static void
lbcat(const char *s)
{
	spool_cat(&lcl, s);
}

static void
lbprintf(const char *fmt, ...)
{
	va_list ap;
	char buf[256];

	va_start(ap, fmt);
	vsnprintf(buf, sizeof buf, fmt, ap);
	va_end(ap);
	lbcat(buf);
}

static int nlcl; /* next loclist index (.LdllN) */

/* ── in-memory assembly-text buffer for the subprogram DIEs ─────────── */
/* The subprogram DIEs are recorded (as GAS directives) while the target
 * emitters run, because their DW_AT_low_pc/high_pc are expressed with
 * `.8byte sym` / `.8byte .Ldwend.sym - sym` which the assembler resolves.
 * dwarf_finish() writes the .debug_info header, the compile-unit DIE and
 * the type DIEs first, then flushes this buffer, then the null terminator. */

static Spool sub;

static void
bcat(const char *s)
{
	spool_cat(&sub, s);
}

static void
bprintf(const char *fmt, ...)
{
	va_list ap;
	char buf[256];

	va_start(ap, fmt);
	vsnprintf(buf, sizeof buf, fmt, ap);
	va_end(ap);
	bcat(buf);
}

/* ── string table (DW_AT_* strp offsets) ────────────────────────────── */
/* Offsets are assigned at intern() time (running total), so DIE text
 * recorded before dwarf_finish() can already carry the final .debug_str
 * offsets; .debug_str is emitted in intern order at the end. */

static size_t strhash(const char *);
static char **strs;
static int *stroff;
static int nstr, cstr, strtab_len;

/* string interner (named dstr to avoid util.c's intern()) */
static int
dstr(const char *s)
{
	static int *htab;   /* index + 1 into strs, by name */
	static size_t hcap;
	size_t n, h, k;
	int i;

	if (2 * (size_t)(nstr + 1) > hcap) {
		hcap = hcap ? 2 * hcap : 1024;
		free(htab);
		htab = emalloc(hcap * sizeof *htab);
		for (i = 0; i < nstr; i++) {
			for (k = strhash(strs[i]) & (hcap - 1); htab[k]; k = (k + 1) & (hcap - 1))
				;
			htab[k] = i + 1;
		}
	}
	h = strhash(s);
	for (k = h & (hcap - 1); htab[k]; k = (k + 1) & (hcap - 1))
		if (strcmp(strs[htab[k] - 1], s) == 0)
			return stroff[htab[k] - 1];
	htab[k] = nstr + 1;
	if (nstr == cstr) {
		cstr = cstr ? cstr * 2 : 64;
		strs = realloc(strs, cstr * sizeof strs[0]);
		stroff = realloc(stroff, cstr * sizeof stroff[0]);
	}
	n = strlen(s) + 1;
	strs[nstr] = emalloc(n);
	memcpy(strs[nstr], s, n);
	stroff[nstr] = strtab_len;
	strtab_len += n;
	return stroff[nstr++];
}

/* ── type table ─────────────────────────────────────────────────────── */

static size_t
strhash(const char *s)
{
	size_t h = 1469598103934665603ull;

	for (; *s; s++)
		h = (h ^ (unsigned char)*s) * 1099511628211ull;
	return h;
}

enum {
	TY_BASE,
	TY_PTR,
	TY_STRUCT,
};

typedef struct Type {
	int kind;
	const char *name;     /* base/struct name (raw, not interned) */
	int enc, sz;    /* TY_BASE */
	int pointee;    /* TY_PTR: type id or -1 */
	DwarfMember *memb;
	int nmemb;      /* TY_STRUCT */
} Type;

static Type *types;
static int ntype, ctype;

/* the types by (kind, name or pointee): index + 1 into types */
static int *thtab;
static size_t thcap;

static size_t
tkey(int kind, const char *name, int pointee)
{
	return (name ? strhash(name) : (size_t)(pointee + 2) * 0x9e3779b97f4a7c15ull)
		^ (size_t)kind * 0xff51afd7ed558ccdull;
}

static size_t
tkey_of(Type *t)
{
	return tkey(t->kind, t->kind == TY_PTR ? 0 : t->name, t->pointee);
}

/* the type of kind and name (or pointee), or the slot to put it in */
static int *
tslot(int kind, const char *name, int pointee)
{
	size_t k;
	int i;

	if (2 * (size_t)(ntype + 1) > thcap) {
		thcap = thcap ? 2 * thcap : 256;
		free(thtab);
		thtab = emalloc(thcap * sizeof *thtab);
		for (i = 0; i < ntype; i++) {
			for (k = tkey_of(&types[i]) & (thcap - 1); thtab[k]; k = (k + 1) & (thcap - 1))
				;
			thtab[k] = i + 1;
		}
	}
	for (k = tkey(kind, name, pointee) & (thcap - 1); thtab[k]; k = (k + 1) & (thcap - 1)) {
		Type *t = &types[thtab[k] - 1];
		if (t->kind == kind && (kind == TY_PTR ? t->pointee == pointee
		: strcmp(t->name, name) == 0))
			break;
	}
	return &thtab[k];
}

static int
newtype(void)
{
	if (ntype == ctype) {
		ctype = ctype ? ctype * 2 : 32;
		types = realloc(types, ctype * sizeof types[0]);
	}
	return ntype++;
}

int
dw_base(const char *name, int enc, int sz)
{
	int i, *sl = tslot(TY_BASE, name, 0);

	if (*sl)
		return *sl - 1;
	i = newtype();
	*sl = i + 1;
	types[i].kind = TY_BASE;
	types[i].name = name;
	types[i].enc = enc;
	types[i].sz = sz;
	return i;
}

int
dw_ptr(int pointee)
{
	int i, *sl = tslot(TY_PTR, 0, pointee);

	if (*sl)
		return *sl - 1;
	i = newtype();
	*sl = i + 1;
	types[i].kind = TY_PTR;
	types[i].pointee = pointee;
	return i;
}

int
dw_struct(const char *name, int size, int nm, DwarfMember *m)
{
	int i, *sl = tslot(TY_STRUCT, name, 0);

	if (*sl)
		return *sl - 1;
	i = newtype();
	*sl = i + 1;
	types[i].kind = TY_STRUCT;
	types[i].name = name;
	types[i].sz = size;
	types[i].nmemb = nm;
	/* deep copy: the caller (data()) may realloc its member array */
	types[i].memb = emalloc(nm * sizeof m[0]);
	memcpy(types[i].memb, m, nm * sizeof m[0]);
	return i;
}

int
dw_cls_base(int cls)
{
	switch (cls) {
	case Ks: return dw_base("f32", DW_ATE_float, 4);
	case Kd: return dw_base("f64", DW_ATE_float, 8);
	case Kl: return dw_base("i64", DW_ATE_signed, 8);
	default: return dw_base("i32", DW_ATE_signed, 4);
	}
}

/* ── functions ──────────────────────────────────────────────────────── */

DwarfFn *
dwarf_fn_new(const char *name, int line)
{
	DwarfFn *fn;

	fn = emalloc(sizeof *fn);
	fn->name = name;
	fn->line = line;
	fn->lastline = line;
	fn->fbreg = -1;
	fn->vars = 0;
	fn->nvars = fn->cvar = 0;
	fn->regs = 0;
	fn->nregs = fn->cregs = 0;
	fn->lblbase = 0;
	fn->lblpfx = ".L";
	fn->nblk = 0;
	fn->regdw = 0;
	return fn;
}

void
dwarf_fn_var(DwarfFn *fn, const char *name, int is_param, int ttype)
{
	int i;

	if (!fn)
		return;
	for (i = 0; i < fn->nvars; i++)
		if (strcmp(fn->vars[i].name, name) == 0) {
			if (is_param)
				fn->vars[i].is_param = 1;
			if (ttype >= 0)
				fn->vars[i].ttype = ttype;
			return;
		}
	if (fn->nvars == fn->cvar) {
		fn->cvar = fn->cvar ? fn->cvar * 2 : 8;
		fn->vars = realloc(fn->vars, fn->cvar * sizeof fn->vars[0]);
	}
	fn->vars[fn->nvars].name = name;
	fn->vars[fn->nvars].is_param = is_param;
	fn->vars[fn->nvars].ttype = ttype;
	fn->vars[fn->nvars].slot = -1;
	fn->vars[fn->nvars].off = 0;
	fn->vars[fn->nvars].ranges = NULL;
	fn->vars[fn->nvars].nranges = 0;
	fn->nvars++;
}

/* ── global variables (data stores) ─────────────────────────────────── */
/* `data @pair = { ... }` becomes a global DW_TAG_variable DIE (abbrev
 * 14) whose DW_AT_location is `DW_OP_addr sym`: the assembler resolves
 * the symbol to its .data address at link time, so gdb can read and
 * write the store by name.  Recorded in the same spool as the
 * subprogram DIEs, so it lands in CU-children order. */

void
dwarf_global(const char *name, int ttype)
{
	char *pfx;

	if (!gflag)
		return;
	pfx = name[0] == '"' ? "" : T.assym;
	bprintf("\t.byte 14\n");                    /* abbrev: variable */
	bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(name));     /* DW_AT_name */
	bprintf("\t.4byte .Ldwt%d - .Ldi_len\n", ttype);    /* DW_AT_type */
	bprintf("\t.byte %d\n", 1 + dwasz());    /* exprloc: op + addr */
	bprintf("\t.byte 0x%02x\n", DW_OP_addr); /* DW_OP_addr */
	bprintf("\t%s %s%s\n", dwaddr(), pfx, name);  /* sym */
	bprintf("\t.byte 1\n");                    /* DW_AT_external */
}

/* ── rega register capture (D3, -O1/-O2 register-resident temps) ────── */
/* rega.c reports every (block, named temp, register) where the temp is
 * in a register, so dwarf.c can build DW_OP_regN / .debug_loclists
 * locations instead of always falling back to the spill slot. */

void
dwarf_reg_rec(DwarfFn *fn, struct Blk *blk, int t, int reg, int replace)
{
	int i;

	if (!fn || !blk)
		return;
	if (replace)
		for (i = 0; i < fn->nregs; i++)
			if (fn->regs[i].blk == blk && fn->regs[i].t == t) {
				fn->regs[i].reg = reg;
				return;
			}
	if (fn->nregs == fn->cregs) {
		fn->cregs = fn->cregs ? fn->cregs * 2 : 64;
		fn->regs = realloc(fn->regs, fn->cregs * sizeof fn->regs[0]);
	}
	fn->regs[fn->nregs].blk = blk;
	fn->regs[fn->nregs].t = t;
	fn->regs[fn->nregs].reg = reg;
	fn->regs[fn->nregs].blkid = -1;
	fn->nregs++;
}

/* qsort helper: order rega captures by (temp, resolved block id) */
static int
regcmp(const void *pa, const void *pb)
{
	const DwarfRegRec *a = pa, *b = pb;

	if (a->t != b->t)
		return a->t - b->t;
	return a->blkid - b->blkid;
}

/* Does temp name tname belong to source variable vname?  ssa() renames
 * redefined temps to "<name>.<n>" (newtmp appends a global counter), so
 * a trailing ".<digits>" suffix is stripped before comparing. */
int
dwarf_same_var(const char *tname, const char *vname)
{
	const char *dot;
	size_t bn;

	if (strcmp(tname, vname) == 0)
		return 1;
	dot = strrchr(tname, '.');
	if (!dot || dot == tname || !dot[1])
		return 0;
	for (bn = 1; dot[bn]; bn++)
		if (!isdigit((unsigned char)dot[bn]))
			return 0;
	bn = dot - tname;
	return bn == strlen(vname) && strncmp(tname, vname, bn) == 0;
}

/* ── sleb128 (fbreg offsets) ────────────────────────────────────────── */

static int
sleb_len(int64_t v)
{
	int n = 1;

	for (;;) {
		uint8_t byte = v & 0x7f;
		v >>= 7;
		if ((v == 0 && !(byte & 0x40)) || (v == -1 && (byte & 0x40)))
			return n;
		n++;
	}
}

/* appends `.byte 0x91 <sleb>` to the subprogram buffer */
static void
bloc_fbreg(int64_t off)
{
	uint8_t b[16];
	int n = 0, more;
	int64_t v = off;

	bprintf("\t.byte %d\n", 1 + sleb_len(off)); /* exprloc length */
	bprintf("\t.byte 0x%02x\n", DW_OP_fbreg);
	do {
		b[n] = v & 0x7f;
		v >>= 7;
		more = !((v == 0 && !(b[n] & 0x40)) || (v == -1 && (b[n] & 0x40)));
		if (more)
			b[n] |= 0x80;
		n++;
	} while (more);
	for (; n > 0; n--)
		bprintf("\t.byte 0x%02x\n", b[n-1]);
}

/* appends `DW_OP_regN` / `DW_OP_regx <uleb>` (no length) to bprintf */
static void
bloc_regbytes(int reg)
{
	if (reg < 32) {
		bprintf("\t.byte 0x%02x\n", DW_OP_reg0 + reg);
	} else {
		bprintf("\t.byte 0x%02x\n", DW_OP_regx);
		bprintf("\t.byte %d\n", reg);
	}
}

static void
bloc_reg(int reg)
{
	if (reg < 32) {
		bprintf("\t.byte 1\n");
		bloc_regbytes(reg);
	} else {
		bprintf("\t.byte 2\n");
		bloc_regbytes(reg);
	}
}

/* Are there rega captures for this var (by temp name)?  Fills *regs
 * (blk->id sorted) / *nregs and returns 1 if any, else 0. */
static int
var_captures(Fn *fn, DwarfVar *v, DwarfRegRec **out, int *nout)
{
	DwarfRegRec *a;
	int i, n, t;

	n = 0;
	for (t = Tmp0; t < fn->ntmp; t++) {
		if (!fn->tmp[t].name || !dwarf_same_var(fn->tmp[t].name, v->name))
			continue;
		for (i = 0; i < fn->dbg->nregs; i++)
			if (fn->dbg->regs[i].t == t)
				n++;
	}
	if (n == 0)
		return 0;
	a = malloc(n * sizeof a[0]);
	n = 0;
	for (t = Tmp0; t < fn->ntmp; t++) {
		if (!fn->tmp[t].name || !dwarf_same_var(fn->tmp[t].name, v->name))
			continue;
		for (i = 0; i < fn->dbg->nregs; i++)
			if (fn->dbg->regs[i].t == t)
				a[n++] = fn->dbg->regs[i];
	}
	qsort(a, n, sizeof a[0], regcmp);
	*out = a;
	*nout = n;
	return 1;
}

/* appends a DW_OP_regN exprloc body (no leading length) to lbprintf */
static void
lbl_regbytes(int reg)
{
	if (reg < 32)
		lbprintf("\t.byte 0x%02x\n", DW_OP_reg0 + reg);
	else {
		lbprintf("\t.byte 0x%02x\n", DW_OP_regx);
		lbprintf("\t.byte %d\n", reg);
	}
}

/* the end label of a function's code: assembler-local, so `foo`'s end can
   never collide with a real function named `foo_end` */
static char *
dwendlbl(const char *name)
{
	static char *buf[4];
	static int k;
	size_t n = strlen(name) + 16;
	char **b = &buf[k++ & 3];

	*b = realloc(*b, n);
	if (name[0] == '"')
		snprintf(*b, n, "\"%sdwend.%s", T.asloc, name + 1);
	else
		snprintf(*b, n, "%sdwend.%s", T.asloc, name);
	return *b;
}

/* emit a .debug_loclists entry for one (blk, reg) capture */
static void
lbl_entry(DwarfFn *fn, int reg, int blk)
{
	lbprintf("\t.byte %d\n", DW_LLE_start_end);
	lbprintf("\t%s %s%d\n", dwaddr(), fn->lblpfx, fn->lblbase + blk);
	if (blk + 1 < fn->nblk)
		lbprintf("\t%s %s%d\n", dwaddr(), fn->lblpfx,
			fn->lblbase + blk + 1);
	else
		lbprintf("\t%s %s\n", dwaddr(), dwendlbl(fn->name));
	if (reg < 32)
		lbprintf("\t.byte 1\n");
	else
		lbprintf("\t.byte 2\n");
	lbl_regbytes(reg);
}

/* ── per-function subprogram DIE ────────────────────────────────────── */

void
dwarf_subprogram(DwarfFn *dbg, Fn *fn, FILE *f)
{
	int i;
	char *pfx;

	if (!gflag || !dbg)
		return;
	dbg->nblk = fn->nblk;
	/* the end label makes `.8byte end - sym` resolvable anywhere */
	pfx = dbg->name[0] == '"' ? "" : T.assym;
	fprintf(f, "%s:\n", dwendlbl(dbg->name));

	bprintf("\t.byte 2\n");                          /* abbrev: subprogram */
	bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(dbg->name));     /* DW_AT_name */
	bprintf("\t%s %s%s\n", dwaddr(), pfx, dbg->name); /* DW_AT_low_pc */
	bprintf("\t%s %s - %s%s\n", dwaddr(),           /* DW_AT_high_pc */
		dwendlbl(dbg->name), pfx, dbg->name);
	bprintf("\t.byte 2\n");                          /* DW_AT_frame_base */
	bprintf("\t.byte 0x%02x\n", DW_OP_breg0 + dbg->fbreg);
	bprintf("\t.byte 0\n");
	for (i = 0; i < dbg->nvars; i++) {
		DwarfVar *v = &dbg->vars[i];
		DwarfRegRec *c;
		int nc, j, reg, single;

		if (v->slot >= 0) {
			bprintf("\t.byte %d\n", v->is_param ? 3 : 4);
			bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(v->name));
			bprintf("\t.4byte .Ldwt%d - .Ldi_len\n", v->ttype);
			bloc_fbreg(v->off);
			continue;
		}
		if (!var_captures(fn, v, &c, &nc)) {
			/* no location (abbrev 9 variable / 10 parameter) */
			bprintf("\t.byte %d\n", v->is_param ? 10 : 9);
			bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(v->name));
			bprintf("\t.4byte .Ldwt%d - .Ldi_len\n", v->ttype);
			continue;
		}
		/* fillcfg re-runs after rega, so captured block ids are stale and
		 * dead blocks got pruned.  Resolve each capture against the final
		 * rpo: drop records whose block is gone (no label anchor exists). */
		for (j = 0; j < nc; j++) {
			uint bi;
			c[j].blkid = -1;
			for (bi = 0; bi < fn->nblk; bi++)
				if (fn->rpo[bi] == c[j].blk) {
					c[j].blkid = bi;
					break;
				}
		}
		for (j = 0; j < nc; )
			if (c[j].blkid < 0)
				c[j] = c[--nc];
			else
				j++;
		qsort(c, nc, sizeof c[0], regcmp);
		if (nc == 0) {
			/* all captures pruned: keep the name with no location */
			bprintf("\t.byte %d\n", v->is_param ? 10 : 9);
			bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(v->name));
			bprintf("\t.4byte .Ldwt%d - .Ldi_len\n", v->ttype);
			free(c);
			continue;
		}
		/* -O1/-O2: the temp is register-resident.  One register for the
		 * whole function -> single DW_OP_regN; otherwise a loclist. */
		single = 1;
		reg = dbg->regdw ? dbg->regdw(c[0].reg) : c[0].reg;
		for (j = 1; j < nc; j++) {
			int rj = dbg->regdw ? dbg->regdw(c[j].reg) : c[j].reg;
			if (rj != reg) {
				single = 0;
				break;
			}
		}
		if (single) {
			bprintf("\t.byte %d\n", v->is_param ? 3 : 4);
			bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(v->name));
			bprintf("\t.4byte .Ldwt%d - .Ldi_len\n", v->ttype);
			bloc_reg(reg);
		} else {
			int l = nlcl++;
			bprintf("\t.byte %d\n", v->is_param ? 13 : 12);
			bprintf("\t.4byte .Ldebug_str0+%d\n", dstr(v->name));
			bprintf("\t.4byte .Ldwt%d - .Ldi_len\n", v->ttype);
			bprintf("\t.4byte .Ldll%d\n", l);
			lbprintf(".Ldll%d:\n", l);
			for (j = 0; j < nc; j++) {
				int rj = dbg->regdw ? dbg->regdw(c[j].reg) : c[j].reg;
				lbl_entry(dbg, rj, c[j].blkid);
			}
			lbprintf("\t.byte 0\n"); /* DW_LLE_end_of_list */
		}
		free(c);
	}
	bprintf("\t.byte 0\n");                          /* end children */
	/* its DIEs are text now: the record is not read again */
	free(dbg->vars);
	free(dbg->regs);
	free(dbg);
	fn->dbg = 0;
}

/* ── final emission ─────────────────────────────────────────────────── */

static void
fstring(FILE *f, const char *s)
{
	fputc('"', f);
	for (; *s; s++) {
		if (*s == '"' || *s == '\\')
			fputc('\\', f);
		fputc(*s, f);
	}
	fputc('"', f);
}

void
dwarf_finish(FILE *f)
{
	int i, j;

	if (!gflag)
		return;

	/* ── .debug_abbrev ──
	 * Every cross-section offset (abbrev, stmt_list, strp, loclists) is a
	 * label, so the linker relocates it: another object's DWARF (a libc
	 * crt1.o built with -g, as musl's is) may come first in the output.
	 * ref4 type references are CU-relative differences (.LdwtN - .Ldi_len). */
	fputs(".section .debug_abbrev\n", f);
	fputs(".Ldebug_abbrev0:\n", f);
	/* 1: compile_unit, children */
	fputs("\t.byte 1, 0x11, 1\n", f);
	fputs("\t.byte 0x25, 0x0e\n", f);   /* DW_AT_producer, strp */
	fputs("\t.byte 0x13, 0x05\n", f);   /* DW_AT_language, data2 */
	fputs("\t.byte 0x03, 0x0e\n", f);   /* DW_AT_name, strp */
	fputs("\t.byte 0x1b, 0x0e\n", f);   /* DW_AT_comp_dir, strp */
	fputs("\t.byte 0x10, 0x17\n", f);   /* DW_AT_stmt_list, sec_offset */
	fputs("\t.byte 0, 0\n", f);
	/* 2: subprogram, children */
	fputs("\t.byte 2, 0x2e, 1\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);   /* name, strp */
	fputs("\t.byte 0x11, 0x01\n", f);   /* low_pc, addr */
	/* high_pc, data8 (data4 on 32-bit targets): an offset */
	fprintf(f, "\t.byte 0x12, 0x%02x\n", dwasz() == 4 ? 0x06 : 0x07);
	fputs("\t.byte 0x40, 0x18\n", f);   /* frame_base, exprloc */
	fputs("\t.byte 0, 0\n", f);
	/* 3: formal_parameter */
	fputs("\t.byte 3, 0x05, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);   /* type, ref4 */
	fputs("\t.byte 0x02, 0x18\n", f);   /* location, exprloc */
	fputs("\t.byte 0, 0\n", f);
	/* 4: variable */
	fputs("\t.byte 4, 0x34, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0x02, 0x18\n", f);
	fputs("\t.byte 0, 0\n", f);
	/* 5: base_type */
	fputs("\t.byte 5, 0x24, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x3e, 0x0b\n", f);   /* encoding, data1 */
	fputs("\t.byte 0x0b, 0x0b\n", f);   /* byte_size, data1 */
	fputs("\t.byte 0, 0\n", f);
	/* 6: pointer_type */
	fputs("\t.byte 6, 0x0f, 0\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0, 0\n", f);
	/* 7: structure_type, children */
	fputs("\t.byte 7, 0x13, 1\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x0b, 0x06\n", f);   /* byte_size, data4 */
	fputs("\t.byte 0, 0\n", f);
	/* 8: member */
	fputs("\t.byte 8, 0x0d, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0x38, 0x06\n", f);   /* data_member_location, data4 */
	fputs("\t.byte 0, 0\n", f);
	/* 9: variable without location */
	fputs("\t.byte 9, 0x34, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0, 0\n", f);
	/* 10: formal_parameter without location */
	fputs("\t.byte 10, 0x05, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0, 0\n", f);
	/* 11: pointer_type without pointee */
	fputs("\t.byte 11, 0x0f, 0\n", f);
	fputs("\t.byte 0, 0\n", f);
	/* 12: variable with .debug_loclists location (D3, -O1/-O2 regs) */
	fputs("\t.byte 12, 0x34, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0x02, 0x17\n", f);   /* location, sec_offset */
	fputs("\t.byte 0, 0\n", f);
	/* 13: formal_parameter with loclist location */
	fputs("\t.byte 13, 0x05, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0x02, 0x17\n", f);
	fputs("\t.byte 0, 0\n", f);
	/* 14: global variable with DW_OP_addr location (data stores) */
	fputs("\t.byte 14, 0x34, 0\n", f);
	fputs("\t.byte 0x03, 0x0e\n", f);
	fputs("\t.byte 0x49, 0x13\n", f);
	fputs("\t.byte 0x02, 0x18\n", f);
	fputs("\t.byte 0x3f, 0x0c\n", f);   /* external, flag */
	fputs("\t.byte 0, 0\n", f);
	fputs("\t.byte 0\n", f);            /* end of abbrev table */

	/* ── .debug_info ── */
	fputs(".section .debug_info\n", f);
	fputs(".Ldi_len:\n", f);
	fputs("\t.4byte .Ldi_end - .Ldi_len - 4\n", f); /* unit length */
	fputs("\t.2byte 5\n", f);                       /* DWARF version */
	fputs("\t.byte 1\n", f);                        /* DW_UT_compile */
	fprintf(f, "\t.byte %d\n", dwasz());           /* address size */
	fputs("\t.4byte .Ldebug_abbrev0\n", f);         /* abbrev offset */
	/* compile unit DIE */
	fputs("\t.byte 1\n", f);                        /* abbrev: CU */
	fprintf(f, "\t.4byte .Ldebug_str0+%d\n", dstr(PRODUCER));  /* DW_AT_producer */
	fputs("\t.2byte 0x1d\n", f);                    /* DW_LANG_C11 */
	fprintf(f, "\t.4byte .Ldebug_str0+%d\n", dstr(cu_name));   /* DW_AT_name */
	fprintf(f, "\t.4byte .Ldebug_str0+%d\n", dstr(cu_dir));    /* DW_AT_comp_dir */
	fputs("\t.4byte .Ldebug_line0\n", f);           /* DW_AT_stmt_list */

	/* type DIEs (their .LdwtN labels are the ref4 targets) */
	for (i = 0; i < ntype; i++) {
		Type *t = &types[i];
		fprintf(f, ".Ldwt%d:\n", i);

		switch (t->kind) {
		case TY_BASE:
			fputs("\t.byte 5\n", f);
			fprintf(f, "\t.4byte .Ldebug_str0+%d\n", dstr(t->name));
			fprintf(f, "\t.byte %d\n", t->enc);
			fprintf(f, "\t.byte %d\n", t->sz);
			break;
		case TY_PTR:
			if (t->pointee >= 0) {
				fputs("\t.byte 6\n", f);
				fprintf(f, "\t.4byte .Ldwt%d - .Ldi_len\n", t->pointee);
			} else
				fputs("\t.byte 11\n", f);
			break;
		case TY_STRUCT:
			fputs("\t.byte 7\n", f);
			fprintf(f, "\t.4byte .Ldebug_str0+%d\n", dstr(t->name));
			fprintf(f, "\t.4byte %d\n", t->sz);
			for (j = 0; j < t->nmemb; j++) {
				fputs("\t.byte 8\n", f);
				fprintf(f, "\t.4byte .Ldebug_str0+%d\n", dstr(t->memb[j].name));
				fprintf(f, "\t.4byte .Ldwt%d - .Ldi_len\n", t->memb[j].ttype);
				fprintf(f, "\t.4byte %d\n", t->memb[j].off);
			}
			fputs("\t.byte 0\n", f); /* end members */
			break;
		}
	}

	/* subprogram DIEs (recorded during emission) */
	spool_out(&sub, f, ".debug_info");
	fputs("\t.byte 0\n", f);            /* end CU children */
	fputs(".Ldi_end:\n", f);

	/* ── .debug_str ── */
	fputs(".section .debug_str\n", f);
	fputs(".Ldebug_str0:\n", f);
	for (i = 0; i < nstr; i++) {
		if (emit_as && i && i % 4096 == 0)
			fputs(".section .debug_str\n", f);  /* spool_out */
		fputs("\t.string ", f);
		fstring(f, strs[i]);
		fputc('\n', f);
	}

	/* the assembler's line program (.file/.loc) starts the object's
	 * .debug_line: the label is its offset 0, relocated when linked */
	fputs(".section .debug_line\n", f);
	fputs(".Ldebug_line0:\n", f);

	/* ── .debug_loclists (D3: -O1/-O2 register ranges) ── */
	if (lcl.len) {
		fputs(".section .debug_loclists\n", f);
		fputs(".Llcl0:\n", f);
		/* DWARF5 header, then the lists; DIEs point at .LdllN as
		 * section offsets (relocated, so other objects' lists may
		 * come first in the linked .debug_loclists) */
		fputs("\t.4byte .Lll_end - .Llcl0 - 4\n", f); /* unit length */
		fputs("\t.2byte 5\n", f);                    /* version */
		fprintf(f, "\t.byte %d\n", dwasz());        /* address size */
		fputs("\t.byte 0\n", f);                     /* segment size */
		fputs("\t.4byte 0\n", f);                    /* offset count */
		spool_out(&lcl, f, ".debug_loclists");
		fputs(".Lll_end:\n", f);
	}
}

/* ── global state ───────────────────────────────────────────────────── */

void
dwarf_init(void)
{
	if (sub.tf)
		fclose(sub.tf);
	if (lcl.tf)
		fclose(lcl.tf);
	memset(&sub, 0, sizeof sub);
	memset(&lcl, 0, sizeof lcl);
	nlcl = 0;
	strs = 0;
	nstr = cstr = strtab_len = 0;
	types = 0;
	ntype = ctype = 0;
	cu_name = "sigil-input.sigil";
	cu_dir = ".";
	/* fix the producer/name/dir offsets up front so they are stable */
	dstr(PRODUCER);
	dstr(cu_name);
	dstr(cu_dir);
}

void
dwarf_set_cu_name(const char *path)
{
	if (gflag) {
		cu_name = path;
		dstr(cu_name);
	}
}
