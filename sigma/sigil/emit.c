#include "all.h"
#include "as/as.h"

enum {
	SecText,
	SecData,
	SecBss,
};

void
emitlnk(char *n, Lnk *l, int s, FILE *f)
{
	static char *sec[2][3] = {
		[0][SecText] = ".text",
		[0][SecData] = ".data",
		[0][SecBss] = ".bss",
		[1][SecText] = ".abort \"unreachable\"",
		[1][SecData] = ".section .tdata,\"awT\"",
		[1][SecBss] = ".section .tbss,\"awT\"",
	};
	char *pfx, *sfx;

	pfx = n[0] == '"' ? "" : T.assym;
	sfx = "";
	if (T.apple && l->thread) {
		l->sec = "__DATA";
		l->secf = "__thread_data,thread_local_regular";
		sfx = "$tlv$init";
		fputs(
			".section __DATA,__thread_vars,"
			"thread_local_variables\n",
			f
		);
		fprintf(f, "%s%s:\n", pfx, n);
		fprintf(f,
			"\t.quad __tlv_bootstrap\n"
			"\t.quad 0\n"
			"\t.quad %s%s%s\n\n",
			pfx, n, sfx
		);
	}
	if (fsections && s == SecText && !l->sec && !l->thread && n[0] != '"')
		fprintf(f, ".section .text.%s,\"ax\",%cprogbits",
			n, T.at ? T.at : '@');
	else if (l->sec) {
		fprintf(f, ".section %s", l->sec);
		if (l->secf)
			fprintf(f, ",%s", l->secf);
	} else
		fputs(sec[l->thread != 0][s], f);
	fputc('\n', f);
	if (l->align)
		fprintf(f, ".balign %d\n", l->align);
	if (l->weak)
		fprintf(f, ".weak %s%s\n", pfx, n);
	else if (l->export)
		fprintf(f, ".globl %s%s\n", pfx, n);
	fprintf(f, "%s%s%s:\n", pfx, n, sfx);
}

void
emitfnlnk(char *n, Lnk *l, FILE *f)
{
	emitlnk(n, l, SecText, f);
}

/* consecutive plain bytes go out as one `.byte a,b,...` line: strings
 * reach sigIL as lists of `b N` items, and a line per byte was half of
 * the assembly the internal assembler parses */
static int64_t pendb[256];
static int npendb;

static void
flushbytes(FILE *f)
{
	int i;

	if (!npendb)
		return;
	if (emit_as) {
		/* straight to the built-in assembler */
		uint8_t b[sizeof pendb / sizeof pendb[0]];
		for (i = 0; i < npendb; i++)
			b[i] = (uint8_t)pendb[i];
		emit_sync();
		as_raw(emit_as->as, b, npendb);
		npendb = 0;
		return;
	}
	fputs("\t.byte ", f);
	for (i = 0; i < npendb; i++)
		fprintf(f, i ? ",%"PRId64 : "%"PRId64, pendb[i]);
	fputc('\n', f);
	npendb = 0;
}

void
emitdat(Dat *d, FILE *f)
{
	static struct {
		char decl[8];
		int64_t mask;
	} di[] = {
		[DB] = {"\t.byte", 0xffL},
		[DH] = {"\t.short", 0xffffL},
		[DW] = {"\t.int", 0xffffffffL},
		[DL] = {"\t.quad", -1L},
		[DO] = {"\t.octa", -1L}, /* i128/u128 (book 28.1.1) */
	};
	static int64_t zero;
	char *p;

	if (npendb && (d->type != DB || d->isstr || d->isref))
		flushbytes(f);
	switch (d->type) {
	case DStart:
		zero = 0;
		break;
	case DEnd:
		if (d->lnk->common) {
			if (zero == -1)
				die("invalid common data definition");
			p = d->name[0] == '"' ? "" : T.assym;
			fprintf(f, ".comm %s%s,%"PRId64,
				p, d->name, zero);
			if (d->lnk->align)
				fprintf(f, ",%d", d->lnk->align);
			fputc('\n', f);
		}
		else if (zero != -1) {
			emitlnk(d->name, d->lnk, SecBss, f);
			fprintf(f, "\t.fill %"PRId64",1,0\n", zero);
		}
		/* ELF: an object symbol with its size, which shared libraries
		 * need (copy relocations take the size from .dynsym) */
		if (!d->lnk->common && !T.apple) {
			p = d->name[0] == '"' ? "" : T.assym;
			fprintf(f, ".type %s%s, %cobject\n"
				".size %s%s, .-%s%s\n", p, d->name,
				T.at ? T.at : '@', p, d->name, p, d->name);
		}
		break;
	case DZ:
		if (zero != -1)
			zero += d->u.num;
		else
			fprintf(f, "\t.fill %"PRId64",1,0\n", d->u.num);
		break;
	default:
		if (zero != -1) {
			emitlnk(d->name, d->lnk, SecData, f);
			if (zero > 0)
				fprintf(f, "\t.fill %"PRId64",1,0\n", zero);
			zero = -1;
		}
		if (d->isstr) {
			if (d->type != DB)
				err("strings only supported for 'b' currently");
			fprintf(f, "\t.ascii %s\n", d->u.str);
		}
		else if (d->isref) {
			p = d->u.ref.name[0] == '"' ? "" : T.assym;
			fprintf(f, "%s %s%s%+"PRId64"\n",
				di[d->type].decl, p, d->u.ref.name,
				d->u.ref.off);
		}
		else if (d->type == DB) {
			if (npendb == (int)(sizeof pendb / sizeof pendb[0]))
				flushbytes(f);
			pendb[npendb++] = d->u.num & di[DB].mask;
		}
		else {
			fprintf(f, "%s %"PRId64"\n",
				di[d->type].decl,
				d->u.num & di[d->type].mask);
		}
		break;
	}
}

typedef struct Asmbits Asmbits;

struct Asmbits {
	bits n;
	int size;
	Asmbits *link;
};

static Asmbits *stash;

int
stashbits(bits n, int size)
{
	Asmbits **pb, *b;
	int i;

	assert(size == 4 || size == 8 || size == 16);
	for (pb=&stash, i=0; (b=*pb); pb=&b->link, i++)
		if (size <= b->size && b->n == n)
			return i;
	b = emalloc(sizeof *b);
	b->n = n;
	b->size = size;
	b->link = 0;
	*pb = b;
	return i;
}

static void
emitfin(FILE *f, char *sec[3])
{
	Asmbits *b;
	int lg, i;
	union { int32_t i; float f; } u;
	union { int64_t i; double f; } uu;

	if (!stash)
		return;
	fprintf(f, "/* floating point constants */\n");
	for (lg=4; lg>=2; lg--)
		for (b=stash, i=0; b; b=b->link, i++) {
			if (b->size == (1<<lg)) {
				fprintf(f,
					".section %s\n"
					".p2align %d\n"
					"%sfp%d:",
					sec[lg-2], lg, T.asloc, i
				);
				if (lg == 4)
					fprintf(f,
						"\n\t.quad %"PRId64
						"\n\t.quad 0\n\n",
						(int64_t)b->n);
				else if (lg == 3) {
					uu.i = b->n;
					fprintf(f,
						"\n\t.quad %"PRId64
						" /* %f */\n\n",
						uu.i, uu.f);
				} else if (lg == 2) {
					u.i = b->n;
					fprintf(f,
						"\n\t.int %"PRId32
						" /* %f */\n\n",
						u.i, (double)u.f);
				}
			}
		}
	while ((b=stash)) {
		stash = b->link;
		free(b);
	}
}

void
elf_emitfin(FILE *f)
{
	static char *sec[3] = { ".rodata", ".rodata", ".rodata" };

	emitfin(f ,sec);
	fprintf(f, ".section .note.GNU-stack,\"\",%cprogbits\n", T.at ? T.at : '@');
}

void
elf_emitfnfin(char *fn, FILE *f)
{
	fprintf(f, ".type %s, %cfunction\n", fn, T.at ? T.at : '@');
	fprintf(f, ".size %s, .-%s\n", fn, fn);
	/* end label for the driver's function symtab (panic backtraces) */
	fprintf(f, ".Lend_%s:\n", fn);
	if (gflag)
		fputs("\t.cfi_endproc\n", f);
}

void
macho_emitfin(FILE *f)
{
	static char *sec[3] = {
		"__TEXT,__literal4,4byte_literals",
		"__TEXT,__literal8,8byte_literals",
		"__TEXT,__literal16,16byte_literals",
	};

	emitfin(f, sec);
}

void
pe_emitfin(FILE *f)
{
	static char *sec[3] = { ".rodata", ".rodata", ".rodata" };

	emitfin(f, sec);
}

static uint32_t *file;
static uint nfile;
static uint curfile;

void
emitdbgfile(char *fn, FILE *f)
{
	uint32_t id;
	uint n;

	id = intern(fn);
	for (n=0; n<nfile; n++)
		if (file[n] == id) {
			/* gas requires positive
			 * file numbers */
			curfile = n + 1;
			return;
		}
	if (!file)
		file = vnew(0, sizeof *file, PHeap);
	vgrow(&file, ++nfile);
	file[nfile-1] = id;
	curfile = nfile;
	/* GAS (2.3x+) requires the filename to be a quoted string */
	fprintf(f, ".file %u \"", curfile);
	for (; *fn; fn++) {
		if (*fn == '"' || *fn == '\\')
			fputc('\\', f);
		fputc(*fn, f);
	}
	fputs("\"\n", f);
}

/* the number of the last file emitdbgfile named */
uint
emitdbgcur(void)
{
	return curfile;
}

void
emitdbgloc(uint line, uint col, FILE *f)
{
	uint fno = col >> DBG_FILE_SHIFT;

	/* a `loc` position names its own file (29.3.1) */
	col &= (1u << DBG_FILE_SHIFT) - 1;
	if (!fno)
		fno = curfile;
	if (col != 0)
		fprintf(f, "\t.loc %u %u %u\n", fno, line, col);
	else
		fprintf(f, "\t.loc %u %u\n", fno, line);
}

/* the template for i: omap is scanned only over the entries of i's op */
char *
omapfind(EmitHooks *h, Ins *i)
{
	Omap *m;
	int o, n;

	m = h->omap;
	if (!h->first) {
		for (n=0; m[n].op != NOp; n++)
			;
		h->first = emalloc(NOp * sizeof h->first[0]);
		h->next = emalloc((n+1) * sizeof h->next[0]);
		for (o=0; o<NOp; o++)
			h->first[o] = -1;
		for (o=n-1; o>=0; o--) {
			h->next[o] = h->first[m[o].op];
			h->first[m[o].op] = o;
		}
	}
	for (o=h->first[i->op]; o>=0; o=h->next[o])
		if (m[o].cls == i->cls || m[o].cls == Ka
		|| (m[o].cls == Ki && KBASE(i->cls) == 0))
			return m[o].fmt;
	die("no match for %s(%c)", optab[i->op].name, "wlsd"[i->cls]);
}

/* one instruction: the target's special cases first, then the ops
 * every target emits the same way, then the omap template */
void
emitinsn(Ins *i, EmitHooks *h, void *e, FILE *f)
{
	if (h->selins && h->selins(i, e))
		return;
	switch (i->op) {
	case Onop:  /* inserted by some passes */
		break;
	case Odbgloc:
		emitdbgloc(i->arg[0].val, i->arg[1].val, f);
		break;
	case Osyscall:
		/* the ABI pass already marshalled the operands (book 29.10) */
		fprintf(f, "\t%s\n", h->syscall);
		break;
	default:
		h->emitf(omapfind(h, i), i, e);
		break;
	}
}

/* the callee of a direct call: a plain symbol, no offset, not TLS */
Con *
callcon(Fn *fn, Ref r)
{
	Con *c;

	c = &fn->con[r.val];
	if (c->type != CAddr || (c->sym.type & SThr) || c->bits.i)
		die("invalid call argument");
	return c;
}

/* a copy into a stack slot, rewritten in place as the store of its
 * class (Ostorew + cls, store class Kw): a source that is not a
 * register (a constant, another slot) is first copied into tmp */
void
copyslot(Ins *i, Ref tmp, EmitHooks *h, void *e, FILE *f)
{
	Ins mv;

	assert(rtype(i->to) == RSlot);
	if (!isreg(i->arg[0])) {
		mv = *i;
		mv.to = tmp;
		emitinsn(&mv, h, e, f);
		i->arg[0] = tmp;
	}
	i->arg[1] = i->to;
	i->to = R;
	i->op = Ostorew + i->cls;
	i->cls = Kw;
}

/* the jump table that follows a Jswitch dispatch: one 32-bit entry per
 * case, the case block's offset from the table (position independent).
 * id0 numbers the function's blocks, word is the directive, bb the
 * target's block label infix. */
void
swtable(Blk *b, uint id0, char *word, char *bb, FILE *f)
{
	uint k, id;

	id = id0 + b->id;
	fprintf(f, "\t.p2align 2\n%ssw%u:\n", T.asloc, id);
	for (k=0; k<b->nsw; k++)
		fprintf(f, "\t%s\t%s%s%d-%ssw%u\n", word,
			T.asloc, bb, id0 + b->sw[k]->id, T.asloc, id);
}
