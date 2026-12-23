
#include "all.h"
#include "../dwarf.h"

static Omap omap[] = {
	{ Oadd,    Ki, "add%k %=, %0, %1" },
	{ Oadd,    Ka, "fadd.%k %=, %0, %1" },
	{ Osub,    Ki, "sub%k %=, %0, %1" },
	{ Osub,    Ka, "fsub.%k %=, %0, %1" },
	{ Oneg,    Ki, "neg%k %=, %0" },
	{ Oneg,    Ka, "fneg.%k %=, %0" },
	{ Odiv,    Ki, "div%k %=, %0, %1" },
	{ Odiv,    Ka, "fdiv.%k %=, %0, %1" },
	{ Orem,    Ki, "rem%k %=, %0, %1" },
	{ Orem,    Kl, "rem %=, %0, %1" },
	{ Oudiv,   Ki, "divu%k %=, %0, %1" },
	{ Ourem,   Ki, "remu%k %=, %0, %1" },
	{ Omul,    Ki, "mul%k %=, %0, %1" },
	{ Omul,    Ka, "fmul.%k %=, %0, %1" },
	{ Oumulh,  Kl, "mulhu %=, %0, %1" },
	{ Osmulh,  Kl, "mulh %=, %0, %1" },
	{ Oand,    Ki, "and %=, %0, %1" },
	{ Oor,     Ki, "or %=, %0, %1" },
	{ Oxor,    Ki, "xor %=, %0, %1" },
	{ Osar,    Ki, "sra%k %=, %0, %1" },
	{ Oshr,    Ki, "srl%k %=, %0, %1" },
	{ Oshl,    Ki, "sll%k %=, %0, %1" },
	{ Ocsltl,  Ki, "slt %=, %0, %1" },
	{ Ocultl,  Ki, "sltu %=, %0, %1" },
	{ Oceqs,   Ki, "feq.s %=, %0, %1" },
	{ Ocges,   Ki, "fge.s %=, %0, %1" },
	{ Ocgts,   Ki, "fgt.s %=, %0, %1" },
	{ Ocles,   Ki, "fle.s %=, %0, %1" },
	{ Oclts,   Ki, "flt.s %=, %0, %1" },
	{ Oceqd,   Ki, "feq.d %=, %0, %1" },
	{ Ocged,   Ki, "fge.d %=, %0, %1" },
	{ Ocgtd,   Ki, "fgt.d %=, %0, %1" },
	{ Ocled,   Ki, "fle.d %=, %0, %1" },
	{ Ocltd,   Ki, "flt.d %=, %0, %1" },
	{ Ostoreb, Kw, "sb %0, %M1" },
	{ Ostoreh, Kw, "sh %0, %M1" },
	{ Ostorew, Kw, "sw %0, %M1" },
	{ Ostorel, Ki, "sd %0, %M1" },
	{ Ostores, Kw, "fsw %0, %M1" },
	{ Ostored, Kw, "fsd %0, %M1" },
	{ Oloadsb, Ki, "lb %=, %M0" },
	{ Oloadub, Ki, "lbu %=, %M0" },
	{ Oloadsh, Ki, "lh %=, %M0" },
	{ Oloaduh, Ki, "lhu %=, %M0" },
	{ Oloadsw, Ki, "lw %=, %M0" },
	/* riscv64 always sign-extends 32-bit
	 * values stored in 64-bit registers
	 */
	{ Oloaduw, Kw, "lw %=, %M0" },
	{ Oloaduw, Kl, "lwu %=, %M0" },
	{ Oload,   Kw, "lw %=, %M0" },
	{ Oload,   Kl, "ld %=, %M0" },
	{ Oload,   Ks, "flw %=, %M0" },
	{ Oload,   Kd, "fld %=, %M0" },
	{ Oextsb,  Ki, "sext.b %=, %0" },
	{ Oextub,  Ki, "zext.b %=, %0" },
	{ Oextsh,  Ki, "sext.h %=, %0" },
	{ Oextuh,  Ki, "zext.h %=, %0" },
	{ Oextsw,  Kl, "sext.w %=, %0" },
	{ Oextuw,  Kl, "zext.w %=, %0" },
	{ Otruncd, Ks, "fcvt.s.d %=, %0" },
	{ Oexts,   Kd, "fcvt.d.s %=, %0" },
	{ Osqrt,   Ka, "fsqrt.%k %=, %0" },
	{ Ostosi,  Kw, "fcvt.w.s %=, %0, rtz" },
	{ Ostosi,  Kl, "fcvt.l.s %=, %0, rtz" },
	{ Ostoui,  Kw, "fcvt.wu.s %=, %0, rtz" },
	{ Ostoui,  Kl, "fcvt.lu.s %=, %0, rtz" },
	{ Odtosi,  Kw, "fcvt.w.d %=, %0, rtz" },
	{ Odtosi,  Kl, "fcvt.l.d %=, %0, rtz" },
	{ Odtoui,  Kw, "fcvt.wu.d %=, %0, rtz" },
	{ Odtoui,  Kl, "fcvt.lu.d %=, %0, rtz" },
	{ Oswtof,  Ka, "fcvt.%k.w %=, %0" },
	{ Ouwtof,  Ka, "fcvt.%k.wu %=, %0" },
	{ Osltof,  Ka, "fcvt.%k.l %=, %0" },
	{ Oultof,  Ka, "fcvt.%k.lu %=, %0" },
	{ Ocast,   Kw, "fmv.x.w %=, %0" },
	{ Ocast,   Kl, "fmv.x.d %=, %0" },
	{ Ocast,   Ks, "fmv.w.x %=, %0" },
	{ Ocast,   Kd, "fmv.d.x %=, %0" },
	{ Ocopy,   Ki, "mv %=, %0" },
	{ Ocopy,   Ka, "fmv.%k %=, %0" },
	{ Oswap,   Ki, "mv %?, %0\n\tmv %0, %1\n\tmv %1, %?" },
	{ Oswap,   Ka, "fmv.%k %?, %0\n\tfmv.%k %0, %1\n\tfmv.%k %1, %?" },
	{ Oreqz,   Ki, "seqz %=, %0" },
	{ Ornez,   Ki, "snez %=, %0" },
	{ Ocall,   Kw, "jalr %0" },
	{ NOp, 0, 0 }
};

static char *rname[] = {
	[FP] = "fp",
	[SP] = "sp",
	[GP] = "gp",
	[TP] = "tp",
	[RA] = "ra",
	[T0] = "t0", "t1", "t2", "t3", "t4", "t5",
	[A0] = "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7",
	[S1] = "s1", "s2", "s3", "s4", "s5", "s6", "s7", "s8",
	       "s9", "s10", "s11",
	[FT0] = "ft0", "ft1", "ft2", "ft3", "ft4", "ft5", "ft6", "ft7",
	        "ft8", "ft9", "ft10",
	[FA0] = "fa0", "fa1", "fa2", "fa3", "fa4", "fa5", "fa6", "fa7",
	[FS0] = "fs0", "fs1", "fs2", "fs3", "fs4", "fs5", "fs6", "fs7",
	        "fs8", "fs9", "fs10", "fs11",
	[T6] = "t6",
	[FT11] = "ft11",
};

static int64_t
slot(Ref r, Fn *fn)
{
	int s;

	s = rsval(r);
	assert(s <= fn->slot);
	if (s < 0)
		return 8 * -s;
	else
		return -4 * (fn->slot - s);
}

static void
emitaddr(Con *c, FILE *f)
{
	assert((c->sym.type & ~SExt) == SGlo);
	fputs(str(c->sym.id), f);
	if (c->bits.i) {
		/* TODO: fix isel to ensure no offset for SGlo */
		if (c->sym.type & SExt)
			die("extern with offset is not supported");
		fprintf(f, "+%"PRIi64, c->bits.i);
	}
}

static void
emitf(char *s, Ins *i, Fn *fn, FILE *f)
{
	static char clschr[] = {'w', 'l', 's', 'd'};
	Ref r;
	int k, c;
	Con *pc;
	int64_t offset;

	fputc('\t', f);
	for (;;) {
		k = i->cls;
		while ((c = *s++) != '%')
			if (!c) {
				fputc('\n', f);
				return;
			} else
				fputc(c, f);
		switch ((c = *s++)) {
		default:
			die("invalid escape");
		case '?':
			if (KBASE(k) == 0)
				fputs("t6", f);
			else
				fputs("ft11", f);
			break;
		case 'k':
			if (i->cls != Kl)
				fputc(clschr[i->cls], f);
			break;
		case '=':
		case '0':
			r = c == '=' ? i->to : i->arg[0];
			assert(isreg(r));
			fputs(rname[r.val], f);
			break;
		case '1':
			r = i->arg[1];
			switch (rtype(r)) {
			default:
				die("invalid second argument");
			case RTmp:
				assert(isreg(r));
				fputs(rname[r.val], f);
				break;
			case RCon:
				pc = &fn->con[r.val];
				assert(pc->type == CBits);
				assert(pc->bits.i >= -2048 && pc->bits.i < 2048);
				fprintf(f, "%d", (int)pc->bits.i);
				break;
			}
			break;
		case 'M':
			c = *s++;
			assert(c == '0' || c == '1');
			r = i->arg[c - '0'];
			switch (rtype(r)) {
			default:
				die("invalid address argument");
			case RTmp:
				fprintf(f, "0(%s)", rname[r.val]);
				break;
			case RCon:
				pc = &fn->con[r.val];
				assert(pc->type == CAddr);
				emitaddr(pc, f);
				if (isstore(i->op)
				|| (isload(i->op) && KBASE(i->cls) == 1)) {
					/* store (and float load)
					 * pseudo-instructions need a
					 * temporary register in which to
					 * load the address
					 */
					fprintf(f, ", t6");
				}
				break;
			case RSlot:
				offset = slot(r, fn);
				assert(offset >= -2048 && offset <= 2047);
				fprintf(f, "%d(fp)", (int)offset);
				break;
			}
			break;
		}
	}
}

static void
loadaddr(Con *c, char *rn, FILE *f)
{
	char off[32];

	switch (c->sym.type) {
	case SGlo:
	case SExt:
		fprintf(f, "\t%s %s, ", c->sym.type == SExt ? "lga" : "lla", rn);
		emitaddr(c, f);
		fputc('\n', f);
		break;
	case SThr:
		if (c->bits.i)
			sprintf(off, "+%"PRIi64, c->bits.i);
		else
			off[0] = 0;
		fprintf(f, "\tlui %s, %%tprel_hi(%s)%s\n",
			rn, str(c->sym.id), off);
		fprintf(f, "\tadd %s, %s, tp, %%tprel_add(%s)%s\n",
			rn, rn, str(c->sym.id), off);
		fprintf(f, "\taddi %s, %s, %%tprel_lo(%s)%s\n",
			rn, rn, str(c->sym.id), off);
		break;
	case SExtThr:
		/* initial-exec TLS: the thread-pointer offset from the GOT */
		assert(!c->bits.i);
		fprintf(f, "\tla.tls.ie %s, %s\n", rn, str(c->sym.id));
		fprintf(f, "\tadd %s, %s, tp\n", rn, rn);
		break;
	}
}

static void
loadcon(Con *c, int r, int k, FILE *f)
{
	char *rn;
	int64_t n;

	rn = rname[r];
	switch (c->type) {
	case CAddr:
		loadaddr(c, rn, f);
		break;
	case CBits:
		n = c->bits.i;
		if (!KWIDE(k))
			n = (int32_t)n;
		if (optlevel >= 2 && !KWIDE(k)) {
			/* book 29.12 favorite: combine lui+addiw explicitly for
			 * 32-bit constants (the `li` pseudo assembles to the same
			 * two instructions, but the book's backend emits them
			 * itself). Constants that fit in 12 bits fall through to
			 * `li`, which is a single addi. */
			int64_t lo = (n << 52) >> 52; /* sign-extended low 12 bits */
			int64_t hi = (n - lo) >> 12;  /* upper 20 bits */
			if (hi != 0) {
				fprintf(f, "\tlui %s, %d\n", rn, (int)(hi & 0xfffff));
				fprintf(f, "\taddiw %s, %s, %"PRIi64"\n", rn, rn, lo);
				break;
			}
		}
		fprintf(f, "\tli %s, %"PRIi64"\n", rn, n);
		break;
	default:
		die("invalid constant");
	}
}

static void
fixmem(Ref *pr, Fn *fn, FILE *f)
{
	Ref r;
	int64_t s;
	Con *c;

	r = *pr;
	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		if (c->type == CAddr)
		if (c->sym.type != SGlo) {
			loadcon(c, T6, Kl, f);
			*pr = TMP(T6);
		}
	}
	if (rtype(r) == RSlot) {
		s = slot(r, fn);
		if (s < -2048 || s > 2047) {
			fprintf(f, "\tli t6, %"PRId64"\n", s);
			fprintf(f, "\tadd t6, fp, t6\n");
			*pr = TMP(T6);
		}
	}
}

static Blk *emit_blk; /* the block being emitted */
static int id0; /* block label base of the current function */

typedef struct E E;

struct E {
	Fn *fn;
	FILE *f;
};

static void emitfv(char *, Ins *, void *);
static int selins(Ins *, void *);

static EmitHooks hooks = {
	.omap = omap,
	.syscall = "ecall",  /* a7 the number, a0..a5 the args */
	.emitf = emitfv,
	.selins = selins,
};

static void
emitins(Ins *i, Fn *fn, FILE *f)
{
	E e = {fn, f};

	emitinsn(i, &hooks, &e, f);
}

static void
emitfv(char *s, Ins *i, void *v)
{
	E *e = v;

	emitf(s, i, e->fn, e->f);
}

/* 1 when i was emitted, 0 when it goes on to the common ops and omap[] */
static int
selins(Ins *i, void *v)
{
	E *e = v;
	Fn *fn = e->fn;
	FILE *f = e->f;
	char *rn;
	int64_t s;

	switch (i->op) {
	default:
		if (isload(i->op))
			fixmem(&i->arg[0], fn, f);
		else if (isstore(i->op))
			fixmem(&i->arg[1], fn, f);
		return 0;
	case Onop:
	case Odbgloc:
	case Osyscall:
		return 0;
	case Ocopy:
		if (req(i->to, i->arg[0]))
			break;
		if (rtype(i->to) == RSlot) {
			/* through the scratch register: t6, or ft11 for
			 * floats (spilled constants and slot-to-slot moves
			 * under register pressure) */
			copyslot(i, TMP(KBASE(i->cls) ? FT11 : T6), &hooks, e, f);
			if (req(i->arg[0], TMP(T6))) {
				int64_t so = slot(i->arg[1], fn);
				if (so < -2048 || so > 2047) {
					/* fixmem needs t6 for the address:
					 * keep the bits in ft11 instead */
					fprintf(f, "\tfmv.%c.x ft11, t6\n",
						i->op == Ostorel ? 'd' : 'w');
					i->arg[0] = TMP(FT11);
					i->op = i->op == Ostorel ? Ostored : Ostores;
				}
			}
			fixmem(&i->arg[1], fn, f);
			return 0;
		}
		assert(isreg(i->to));
		switch (rtype(i->arg[0])) {
		case RCon:
			loadcon(&fn->con[i->arg[0].val], i->to.val, i->cls, f);
			break;
		case RSlot:
			i->op = Oload;
			fixmem(&i->arg[0], fn, f);
			return 0;
		default:
			assert(isreg(i->arg[0]));
			return 0;
		}
		break;
	case Oswitch: {
		/* the jump table dispatch (see selswitch): the index is
		 * clobbered, t6 is scratch; table entries are offsets from
		 * the table. The default branch is a j (its reach is far
		 * longer than a conditional branch's). */
		Blk *b = emit_blk;
		uint id = id0 + b->id;
		char *x = rname[i->arg[0].val];

		fprintf(f,
			"\tli t6, %u\n"
			"\tbltu %s, t6, .Lswg%u\n"
			"\tj .L%d\n"
			".Lswg%u:\n"
			"\tlla t6, .Lsw%u\n"
			"\tslli %s, %s, 2\n"
			"\tadd %s, %s, t6\n"
			"\tlw %s, 0(%s)\n"
			"\tadd %s, %s, t6\n"
			"\tjr %s\n",
			b->nsw, x, id, id0 + b->s1->id, id, id,
			x, x, x, x, x, x, x, x, x);
		swtable(b, id0, ".word", "", f);
		break;
	}
	case Oaddr:
		assert(rtype(i->arg[0]) == RSlot);
		rn = rname[i->to.val];
		s = slot(i->arg[0], fn);
		if (-s < 2048) {
			fprintf(f, "\tadd %s, fp, %"PRId64"\n", rn, s);
		} else {
			fprintf(f,
				"\tli %s, %"PRId64"\n"
				"\tadd %s, fp, %s\n",
				rn, s, rn, rn
			);
		}
		break;
	case Ocall:
		if (rtype(i->arg[0]) != RCon)
			return 0;
		fprintf(f, "\tcall %s\n", str(callcon(fn, i->arg[0])->sym.id));
		break;
	case Osalloc:
		emitf("sub sp, sp, %0", i, fn, f);
		if (!req(i->to, R))
			emitf("mv %=, sp", i, fn, f);
		break;
	}
	return 1;
}

/*

  Stack-frame layout:

  +=============+
  | varargs     |
  |  save area  |
  +-------------+
  |  saved ra   |
  |  saved fp   |
  +-------------+ <- fp
  |    ...      |
  | spill slots |
  |    ...      |
  +-------------+
  |    ...      |
  |   locals    |
  |    ...      |
  +-------------+
  |   padding   |
  +-------------+
  | callee-save |
  |  registers  |
  +=============+

*/

/* no-libc program entry (book 29.5.4, 30.2): Linux RISC-V 64 _start.
 * At entry sp points to argc; sp+8 is argv. Calls the given entry
 * symbol (main by convention) with argc/argv, then exits with main's
 * return value via SYS_exit (93). */
void
rv64_emitstart(FILE *f, const char *sym)
{
	fputs(".text\n", f);
	fputs(".balign 16\n", f);
	fputs(".globl _start\n", f);
	fputs("_start:\n", f);
	/* the linker relaxes symbol addresses to gp-relative forms; with no
	 * libc crt to set it, gp is initialized here (unrelaxed itself) */
	fputs(".option push\n.option norelax\n", f);
	fputs("\tlla gp, __global_pointer$\n", f);
	fputs(".option pop\n", f);
	/* thread-local storage: the runtime's __sigma_tls_init maps the main
	 * thread's block (layout 3); 0 when the program has none */
	if (start_tls) {
		fputs("\tmv a0, sp\n", f);
		fputs("\tli a1, 3\n", f);
		fprintf(f, "\tcall %s__sigma_tls_init\n", T.assym);
		fputs("\tbeqz a0, 1f\n", f);
		fputs("\tmv tp, a0\n", f);
		fputs("1:\n", f);
	}
	fprintf(f, "\tld a0, 0(sp)\n");		/* argc */
	fprintf(f, "\taddi a1, sp, 8\n");		/* argv */
	fprintf(f, "\tcall %s%s\n", T.assym, sym);
	fprintf(f, "\tli a7, 93\n");			/* SYS_exit */
	fputs("\tecall\n", f);
	fputs(".type _start, @function\n", f);
	fputs(".size _start, .-_start\n", f);
}

/* the frame: fp, ra, the slots, the callee-saved registers (frame
 * bytes below fp) */
static void
prolog(Fn *fn, FILE *f, int frame)
{
	int off, *pr, r;

	if (fn->vararg) {
		/* TODO: only need space for registers
		 * unused by named arguments
		 */
		fprintf(f, "\tadd sp, sp, -64\n");
		if (gflag)
			fputs("\t.cfi_def_cfa_offset 72\n", f);
		for (r=A0; r<=A7; r++)
			fprintf(f,
				"\tsd %s, %d(sp)\n",
				rname[r], 8 * (r - A0)
			);
	}
	fprintf(f, "\tsd fp, -16(sp)\n");
	if (gflag)
		fprintf(f, "\t.cfi_offset fp, -%d\n", 24 + (fn->vararg ? 64 : 0));
	fprintf(f, "\tsd ra, -8(sp)\n");
	if (gflag)
		fprintf(f, "\t.cfi_offset ra, -%d\n", 16 + (fn->vararg ? 64 : 0));
	fprintf(f, "\tadd fp, sp, -16\n");
	if (gflag)
		fprintf(f, "\t.cfi_def_cfa fp, %d\n", 24 + (fn->vararg ? 64 : 0));

	if (frame <= 2048)
		fprintf(f,
			"\tadd sp, sp, -%d\n",
			frame
		);
	else
		fprintf(f,
			"\tli t6, %d\n"
			"\tsub sp, sp, t6\n",
			frame
		);
	/* cfa stays fp-relative (fp + 24 + vararg): fp never moves, so
	 * the rule also holds for dynalloc/alloca frames whose sp drops
	 * below the frame (unlike a sp-relative offset, which would read
	 * the wrong slots after alloca). */
	for (pr=rv64_rclob, off=0; *pr>=0; pr++) {
		if (fn->reg & BIT(*pr)) {
			fprintf(f,
				"\t%s %s, %d(sp)\n",
				*pr < FT0 ? "sd" : "fsd",
				rname[*pr], off
			);
			off += 8;
		}
	}
}

void
rv64_emitfn(Fn *fn, FILE *f)
{
	int lbl, neg, off, frame, *pr, bare;
	Blk *b, *s, *save;
	Ins *i, ii;

	emitfnlnk(fn->name, &fn->lnk, f);
	if (gflag && fn->dbg)
		emitdbgloc(fn->dbg->line, DBG_COL1(fn->dbg, file), f);
	/* -g (book 26.2): .cfi directives -> .eh_frame so a panic's
	 * glibc backtrace() can unwind. CFA + fp/ra suffice: the return
	 * address lives in ra, restored from the frame. */
	if (gflag) {
		fputs("\t.cfi_startproc\n", f);
		/* the return address sits at [sp] on entry, so cfa = sp + 8 */
		fputs("\t.cfi_def_cfa_offset 8\n", f);
	}

	frame = (16 + 4 * fn->slot + 15) & ~15;
	for (pr=rv64_rclob; *pr>=0; pr++) {
		if (fn->reg & BIT(*pr))
			frame += 8;
	}
	frame = (frame + 15) & ~15;
	/* C082 — frame size exceeds the RISC-V limit (book 29.14) */
	if ((uint64_t)frame > 0x7fffffffull)
		codeerr(CFrameTooBig,
			"frame size %d exceeds the RISC-V 64 limit (2 GiB)", frame);

	save = shrinkwrap(fn, rv64_rclob, 0, 0);
	bare = 0;
	if (!save)
		prolog(fn, f, frame);

	for (lbl=0, b=fn->start; b; b=b->link) {
		/* -g: label every block so DW_OP_regN loclist ranges (D3)
		 * have stable anchors (.L<id0+id>). */
		if (gflag || lbl || b->npred > 1)
			fprintf(f, ".L%d:\n", id0+b->id);
		emit_blk = b;
		if (save) {
			bare = !dom(save, b);
			if (b == save)
				prolog(fn, f, frame);
		}
		for (i=b->ins; i!=&b->ins[b->nins]; i++)
			emitins(i, fn, f);
		lbl = 1;
		switch (b->jmp.type) {
		case Jswitch:
			/* the dispatch is the Oswitch instruction */
			break;
		case Jhlt:
			fprintf(f, "\tebreak\n");
			break;
		case Jret0:
			if (bare) {
				/* shrink-wrapped: this path never set the frame up */
				fputs("\tret\n", f);
				break;
			}
			if (gflag && fn->dbg)
				emitdbgloc(fn->dbg->lastline, DBG_COL1(fn->dbg, lastfile), f);
			if (gflag)
				fputs("\t.cfi_remember_state\n", f);
			if (fn->dynalloc) {
				if (frame - 16 <= 2048)
					fprintf(f,
						"\tadd sp, fp, -%d\n",
						frame - 16
					);
				else
					fprintf(f,
						"\tli t6, %d\n"
						"\tsub sp, fp, t6\n",
						frame - 16
					);
			}
			for (pr=rv64_rclob, off=0; *pr>=0; pr++) {
				if (fn->reg & BIT(*pr)) {
					fprintf(f,
						"\t%s %s, %d(sp)\n",
						*pr < FT0 ? "ld" : "fld",
						rname[*pr], off
					);
					off += 8;
				}
			}
			fprintf(f,
				"\tadd sp, fp, %d\n",
				16 + fn->vararg * 64
			);
			if (gflag)
				fputs("\t.cfi_def_cfa sp, 8\n", f);
			fputs("\tld ra, 8(fp)\n", f);
			if (gflag)
				fputs("\t.cfi_restore ra\n", f);
			fputs("\tld fp, 0(fp)\n", f);
			if (gflag)
				fputs("\t.cfi_restore fp\n", f);
			fputs("\tret\n", f);
			/* blocks after the epilogue (e.g. a chk panic block) still
			 * have the frame up: revert the unwind state. */
			if (gflag)
				fputs("\t.cfi_restore_state\n", f);
			break;
		case Jjmp:
		Jmp:
			if (b->s1 != b->link)
				fprintf(f, "\tj .L%d\n", id0+b->s1->id);
			else
				lbl = 0;
			break;
		case Jjnz:
			neg = 0;
			if (b->link == b->s2) {
				s = b->s1;
				b->s1 = b->s2;
				b->s2 = s;
				neg = 1;
			}
			if (rtype(b->jmp.arg) == RSlot) {
				ii.arg[0] = b->jmp.arg;
				/* a frame past 2 KiB: the slot address goes via t6 */
				fixmem(&ii.arg[0], fn, f);
				emitf("lw t6, %M0", &ii, fn, f);
				b->jmp.arg = TMP(T6);
			}
			assert(isreg(b->jmp.arg));
			fprintf(f,
				"\tb%sz %s, .L%d\n",
				neg ? "ne" : "eq",
				rname[b->jmp.arg.val],
				id0+b->s2->id
			);
			goto Jmp;
		}
	}
	if (gflag && fn->dbg)
		fn->dbg->lblbase = id0; /* base of this fn's .L labels */
	id0 += fn->nblk;
	T.emitdwarf(fn, f);
	elf_emitfnfin(fn->name, f);
}

/* internal reg -> DWARF reg number (DWARF RISC-V: x0..x31, f0..f31) */
static int
rv64_regdw(int r)
{
	switch (r) {
	case RA:  return 1;
	case SP:  return 2;
	case GP:  return 3;
	case TP:  return 4;
	case T0:  return 5;
	case T1:  return 6;
	case T2:  return 7;
	case FP:  return 8;   /* x8 = fp/s0 */
	case S1:  return 9;
	case A0:  return 10;
	case A1:  return 11;
	case A2:  return 12;
	case A3:  return 13;
	case A4:  return 14;
	case A5:  return 15;
	case A6:  return 16;
	case A7:  return 17;
	case S2:  return 18;
	case S3:  return 19;
	case S4:  return 20;
	case S5:  return 21;
	case S6:  return 22;
	case S7:  return 23;
	case S8:  return 24;
	case S9:  return 25;
	case S10: return 26;
	case S11: return 27;
	case T3:  return 28;
	case T4:  return 29;
	case T5:  return 30;
	default:
		if (r >= FT0 && r <= FT10)
			return 32 + (r - FT0); /* f0..f10 */
		if (r >= FA0 && r <= FA7)
			return 42 + (r - FA0); /* f10..f17 */
		if (r >= FS0 && r <= FS11)
			return 40 + (r - FS0); /* f8..f19 */
		return -1;
	}
}

void
rv64_emitdwarf(Fn *fn, FILE *f)
{
	DwarfFn *dbg = fn->dbg;
	int i;

	if (!gflag || !dbg)
		return;
	dbg->regdw = rv64_regdw;
	dbg->lblpfx = ".L";
	dbg->fbreg = 8; /* fp */
	for (i = 0; i < dbg->nvars; i++) {
		DwarfVar *v = &dbg->vars[i];
		if (v->slot < 0)
			continue;
		v->off = -4 * (int64_t)(fn->slot - v->slot);
	}
	dwarf_subprogram(dbg, fn, f);
}
