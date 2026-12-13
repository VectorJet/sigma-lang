#include "all.h"
#include "../dwarf.h"

/* GNU as, unified syntax, ARM state, ARMv4T.
 *
 * Frame, from the stack pointer up:
 *
 *   sp, fp -> +-------------+
 *             |  padding    |
 *             |   locals    |   slot s at fp + padding + 4*s
 *             | spill slots |
 *             | callee-save |
 *             |  registers  |
 *             +-------------+   <- fp + frame
 *             |  saved fp   |
 *             |  saved lr   |
 *             +-------------+   <- fp + frame + 8: the caller's sp at
 *             |  stack args |      the call, where incoming stack words
 *             +-------------+      start
 *
 * lr is free inside the body (the return address is in the frame), so it
 * is the emitter's scratch register; ip carries a closure environment or
 * a system call number into a call and is not touched in between.
 *
 * Constants that need more than a mov/mvn and one orr come from the
 * literal pool (ldr rd, =value). A pool must be within 4 KiB of its
 * loads, so every ~3.5 KiB of code a branch jumps over a .ltorg. */

typedef struct E E;

struct E {
	FILE *f;
	Fn *fn;
	uint64_t frame;
	uint padding;
	int pend;  /* literal pool entries since the last .ltorg */
	int since; /* bytes of code since the first of them (upper bound) */
};

#define CMP(X) \
	X(Cieq,       "eq", "ne") \
	X(Cine,       "ne", "eq") \
	X(Cisge,      "ge", "lt") \
	X(Cisgt,      "gt", "le") \
	X(Cisle,      "le", "gt") \
	X(Cislt,      "lt", "ge") \
	X(Ciuge,      "hs", "lo") \
	X(Ciugt,      "hi", "ls") \
	X(Ciule,      "ls", "hi") \
	X(Ciult,      "lo", "hs") \
	X(NCmpI+Cfeq, "eq", "ne") \
	X(NCmpI+Cfge, "ge", "lt") \
	X(NCmpI+Cfgt, "gt", "le") \
	X(NCmpI+Cfle, "ls", "hi") \
	X(NCmpI+Cflt, "mi", "pl") \
	X(NCmpI+Cfne, "ne", "eq") \
	X(NCmpI+Cfo,  "vc", "vs") \
	X(NCmpI+Cfuo, "vs", "vc")

static char *ctoa[][2] = {
#define X(c, s, n) [c] = {s, n},
	CMP(X)
#undef X
};

static char *
rname(int r)
{
	static char buf[4][8];
	static int n;
	char *b;

	if (r == FP)
		return "fp";
	if (r == IP)
		return "ip";
	if (r == SP)
		return "sp";
	if (r == LR)
		return "lr";
	if (r < R0 || r > R10)
		die("invalid register");
	b = buf[n++ & 3];
	sprintf(b, "r%d", r-R0);
	return b;
}

static char *
reg(Ref r)
{
	assert(isreg(r));
	return rname(r.val);
}

static uint64_t
slot(Ref r, E *e)
{
	int s;

	s = rsval(r);
	if (s == -1)
		return e->frame + 8;
	if (s < 0)
		return e->frame + 8 - (s+2);
	return e->padding + 4 * s;
}

static void
pool(E *e)
{
	if (!e->pend)
		e->since = 0;
	e->pend = 1;
}

/* rd = value, in as few instructions as the encodings allow */
static void
loadcon(char *rd, uint32_t n, E *e)
{
	uint32_t c[4], v;
	int k, p;

	if (arm32_encimm(n)) {
		fprintf(e->f, "\tmov\t%s, #%"PRIu32"\n", rd, n);
		return;
	}
	if (arm32_encimm(~n)) {
		fprintf(e->f, "\tmvn\t%s, #%"PRIu32"\n", rd, ~n);
		return;
	}
	/* chunks of 8 bits at even positions */
	for (k=0, v=n; v && k<4; k++) {
		for (p=0; !((v >> p) & 3); p+=2)
			;
		c[k] = v & (0xffu << p);
		v &= ~c[k];
	}
	if (k == 2) {
		fprintf(e->f, "\tmov\t%s, #%"PRIu32"\n", rd, c[0]);
		fprintf(e->f, "\torr\t%s, %s, #%"PRIu32"\n", rd, rd, c[1]);
		return;
	}
	fprintf(e->f, "\tldr\t%s, =%"PRIu32"\n", rd, n);
	pool(e);
}

/* rd = rn + n (or rn - n) */
static void
addimm(char *rd, char *rn, uint64_t n, int sub, E *e)
{
	char *t;

	if (n == 0 && !strcmp(rd, rn))
		return;
	if (arm32_encimm((uint32_t)n)) {
		fprintf(e->f, "\t%s\t%s, %s, #%"PRIu32"\n",
			sub ? "sub" : "add", rd, rn, (uint32_t)n);
		return;
	}
	t = strcmp(rd, rn) ? rd : "lr";
	loadcon(t, (uint32_t)n, e);
	fprintf(e->f, "\t%s\t%s, %s, %s\n", sub ? "sub" : "add", rd, rn, t);
}

static void
loadaddr(Con *c, char *rd, E *e)
{
	char *l;

	if (c->sym.type != SGlo)
		die("arm32: external and thread-local symbols are not supported");
	l = str(c->sym.id);
	fprintf(e->f, "\tldr\t%s, =%s", rd, l);
	if (c->bits.i)
		fprintf(e->f, "%+"PRId64, c->bits.i);
	fputc('\n', e->f);
	pool(e);
}

static void emitins(Ins *, E *);
static Blk *emit_blk; /* the block being emitted */
static int id0; /* block label base of the current function */

/* the operand 2 of a data-processing instruction */
static char *
op2(Ref r, E *e)
{
	static char buf[4][16];
	static int n;
	char *b;

	if (rtype(r) == RTmp)
		return reg(r);
	assert(rtype(r) == RCon && e->fn->con[r.val].type == CBits);
	b = buf[n++ & 3];
	sprintf(b, "#%"PRIu32, (uint32_t)e->fn->con[r.val].bits.i);
	return b;
}

/* the address operand of a load or store of access size sz (the
 * halfword and signed byte forms reach only +-255) */
static char *
mem(Ref r, int sz, E *e)
{
	static char buf[4][24];
	static int n;
	char *b;
	uint64_t off;

	b = buf[n++ & 3];
	switch (rtype(r)) {
	default:
		die("arm32: unhandled memory operand");
	case RTmp:
		sprintf(b, "[%s]", reg(r));
		break;
	case RSlot:
		off = slot(r, e);
		if (off <= (uint64_t)sz) {
			sprintf(b, "[fp, #%"PRIu64"]", off);
		} else {
			addimm("lr", "fp", off, 0, e);
			sprintf(b, "[lr]");
		}
		break;
	}
	return b;
}

static void
emitins(Ins *i, E *e)
{
	FILE *f = e->f;
	Con *c;
	char *mn, *rd;
	int k;
	uint32_t n;
	Ref r;

	if (i->cls == Kl || KBASE(i->cls) == 1)
		if (i->op != Ocall && i->op != Onop)
			die("arm32: %s(%c): 64-bit and floating point values are "
				"not supported here", optab[i->op].name,
				"wlsd"[i->cls]);
	switch (i->op) {
	default:
		if (INRANGE(i->op, Oflag, Oflag1)) {
			k = i->op - Oflag;
			if (k >= NCmpI)
				die("arm32: floating point is not supported yet");
			rd = reg(i->to);
			fprintf(f, "\tmov\t%s, #0\n", rd);
			fprintf(f, "\tmov%s\t%s, #1\n", ctoa[k][0], rd);
			break;
		}
		die("no match for %s(%c)", optab[i->op].name, "wlsd"[i->cls]);
	case Onop:
		break;
	case Oadd:
	case Osub:
	case Oand:
	case Oor:
	case Oxor:
		mn = i->op == Oadd ? "add" : i->op == Osub ? "sub"
			: i->op == Oand ? "and" : i->op == Oor ? "orr" : "eor";
		rd = reg(i->to);
		if (rtype(i->arg[1]) == RCon) {
			n = (uint32_t)e->fn->con[i->arg[1].val].bits.i;
			if (i->op == Oand && !arm32_encimm(n) && arm32_encimm(~n)) {
				fprintf(f, "\tbic\t%s, %s, #%"PRIu32"\n",
					rd, reg(i->arg[0]), ~n);
				break;
			}
			if (i->op == Oxor && n == 0xffffffffu) {
				fprintf(f, "\tmvn\t%s, %s\n", rd, reg(i->arg[0]));
				break;
			}
			if (!arm32_encimm(n)) {
				/* not selected as an immediate: through lr */
				loadcon("lr", n, e);
				fprintf(f, "\t%s\t%s, %s, lr\n",
					mn, rd, reg(i->arg[0]));
				break;
			}
		}
		fprintf(f, "\t%s\t%s, %s, %s\n",
			mn, rd, reg(i->arg[0]), op2(i->arg[1], e));
		break;
	case Oswap:
		/* a cycle of register moves (rega): through lr */
		fprintf(f, "\tmov\tlr, %s\n", reg(i->arg[0]));
		fprintf(f, "\tmov\t%s, %s\n", reg(i->arg[0]), reg(i->arg[1]));
		fprintf(f, "\tmov\t%s, lr\n", reg(i->arg[1]));
		break;
	case Oneg:
		fprintf(f, "\trsb\t%s, %s, #0\n", reg(i->to), reg(i->arg[0]));
		break;
	case Omul:
		/* ARMv4: the destination must not be the first source */
		rd = reg(i->to);
		if (i->to.val != i->arg[0].val)
			fprintf(f, "\tmul\t%s, %s, %s\n",
				rd, reg(i->arg[0]), reg(i->arg[1]));
		else if (i->to.val != i->arg[1].val)
			fprintf(f, "\tmul\t%s, %s, %s\n",
				rd, reg(i->arg[1]), reg(i->arg[0]));
		else {
			fprintf(f, "\tmov\tlr, %s\n", reg(i->arg[0]));
			fprintf(f, "\tmul\t%s, lr, %s\n", rd, reg(i->arg[1]));
		}
		break;
	case Oshl:
	case Oshr:
	case Osar:
		mn = i->op == Oshl ? "lsl" : i->op == Oshr ? "lsr" : "asr";
		rd = reg(i->to);
		if (rtype(i->arg[1]) == RCon) {
			n = (uint32_t)e->fn->con[i->arg[1].val].bits.i & 31;
			if (n == 0)
				fprintf(f, "\tmov\t%s, %s\n", rd, reg(i->arg[0]));
			else
				fprintf(f, "\t%s\t%s, %s, #%"PRIu32"\n",
					mn, rd, reg(i->arg[0]), n);
		} else {
			/* counts are taken modulo 32 */
			fprintf(f, "\tand\tlr, %s, #31\n", reg(i->arg[1]));
			fprintf(f, "\t%s\t%s, %s, lr\n", mn, rd, reg(i->arg[0]));
		}
		break;
	case Oextsb:
	case Oextsh:
		k = i->op == Oextsb ? 24 : 16;
		rd = reg(i->to);
		fprintf(f, "\tlsl\t%s, %s, #%d\n", rd, reg(i->arg[0]), k);
		fprintf(f, "\tasr\t%s, %s, #%d\n", rd, rd, k);
		break;
	case Oextub:
		fprintf(f, "\tand\t%s, %s, #255\n", reg(i->to), reg(i->arg[0]));
		break;
	case Oextuh:
		rd = reg(i->to);
		fprintf(f, "\tlsl\t%s, %s, #16\n", rd, reg(i->arg[0]));
		fprintf(f, "\tlsr\t%s, %s, #16\n", rd, rd);
		break;
	case Oacmp:
	case Oacmn:
		mn = i->op == Oacmp ? "cmp" : "cmn";
		if (rtype(i->arg[1]) == RCon
		&& !arm32_encimm((uint32_t)e->fn->con[i->arg[1].val].bits.i)) {
			loadcon("lr", (uint32_t)e->fn->con[i->arg[1].val].bits.i, e);
			fprintf(f, "\t%s\t%s, lr\n", mn, reg(i->arg[0]));
			break;
		}
		fprintf(f, "\t%s\t%s, %s\n", mn, reg(i->arg[0]), op2(i->arg[1], e));
		break;
	case Oloadsb:
		fprintf(f, "\tldrsb\t%s, %s\n", reg(i->to), mem(i->arg[0], 255, e));
		break;
	case Oloadub:
		fprintf(f, "\tldrb\t%s, %s\n", reg(i->to), mem(i->arg[0], 4095, e));
		break;
	case Oloadsh:
		fprintf(f, "\tldrsh\t%s, %s\n", reg(i->to), mem(i->arg[0], 255, e));
		break;
	case Oloaduh:
		fprintf(f, "\tldrh\t%s, %s\n", reg(i->to), mem(i->arg[0], 255, e));
		break;
	case Oloadsw:
	case Oloaduw:
	case Oload:
		fprintf(f, "\tldr\t%s, %s\n", reg(i->to), mem(i->arg[0], 4095, e));
		break;
	case Ostoreb:
		fprintf(f, "\tstrb\t%s, %s\n", reg(i->arg[0]), mem(i->arg[1], 4095, e));
		break;
	case Ostoreh:
		fprintf(f, "\tstrh\t%s, %s\n", reg(i->arg[0]), mem(i->arg[1], 255, e));
		break;
	case Ostorew:
		fprintf(f, "\tstr\t%s, %s\n", reg(i->arg[0]), mem(i->arg[1], 4095, e));
		break;
	case Ocopy:
		if (req(i->to, i->arg[0]))
			break;
		if (rtype(i->to) == RSlot) {
			r = i->to;
			if (!isreg(i->arg[0])) {
				i->to = TMP(LR);
				emitins(i, e);
				i->arg[0] = i->to;
			}
			i->op = Ostorew;
			i->cls = Kw;
			i->arg[1] = r;
			emitins(i, e);
			break;
		}
		rd = reg(i->to);
		switch (rtype(i->arg[0])) {
		case RCon:
			c = &e->fn->con[i->arg[0].val];
			if (c->type == CAddr)
				loadaddr(c, rd, e);
			else
				loadcon(rd, (uint32_t)c->bits.i, e);
			break;
		case RSlot:
			i->op = Oload;
			emitins(i, e);
			break;
		default:
			fprintf(f, "\tmov\t%s, %s\n", rd, reg(i->arg[0]));
			break;
		}
		break;
	case Oaddr:
		assert(rtype(i->arg[0]) == RSlot);
		addimm(reg(i->to), "fp", slot(i->arg[0], e), 0, e);
		break;
	case Oswitch: {
		/* the jump table dispatch (see selswitch): pc reads as the
		 * address of the instruction two ahead, which is the table
		 * once the nop is skipped */
		Blk *b = emit_blk;
		uint u;

		if (arm32_encimm(b->nsw))
			fprintf(f, "\tcmp\t%s, #%u\n", reg(i->arg[0]), b->nsw);
		else {
			loadcon("lr", b->nsw, e);
			fprintf(f, "\tcmp\t%s, lr\n", reg(i->arg[0]));
		}
		fprintf(f, "\tbhs\t%s%d\n", T.asloc, id0 + b->s1->id);
		fprintf(f, "\tldr\tpc, [pc, %s, lsl #2]\n", reg(i->arg[0]));
		fprintf(f, "\tnop\n");
		for (u=0; u<b->nsw; u++)
			fprintf(f, "\t.word\t%s%d\n", T.asloc, id0 + b->sw[u]->id);
		e->since += 4 * b->nsw;
		break;
	}
	case Osyscall: {
		/* ip holds the number, r0-r3 the first arguments; the ones
		 * after them wait on the stack. r4-r7 belong to the caller, so
		 * they are saved around the call. */
		int nstk = (i->arg[1].val >> 9) & 7;

		if (nstk) {
			fprintf(f, "\tpush\t{r4, r5, r6, r7}\n");
			for (k=0; k<nstk; k++)
				fprintf(f, "\tldr\tr%d, [sp, #%d]\n", 4+k, 16+4*k);
		} else
			fprintf(f, "\tstr\tr7, [sp, #-4]!\n");
		fprintf(f, "\tmov\tr7, ip\n\tsvc\t#0\n");
		if (nstk)
			fprintf(f, "\tpop\t{r4, r5, r6, r7}\n");
		else
			fprintf(f, "\tldr\tr7, [sp], #4\n");
		break;
	}
	case Ocall:
		if (rtype(i->arg[0]) != RCon) {
			/* ARMv4T has no blx: lr = the instruction after the bx */
			fprintf(f, "\tmov\tlr, pc\n\tbx\t%s\n", reg(i->arg[0]));
			break;
		}
		c = &e->fn->con[i->arg[0].val];
		if (c->type != CAddr
		|| (c->sym.type & SThr)
		|| c->bits.i)
			die("invalid call argument");
		fprintf(f, "\tbl\t%s\n", str(c->sym.id));
		break;
	case Osalloc:
		rd = "sp";
		if (rtype(i->arg[0]) == RCon)
			addimm("sp", "sp",
				(uint32_t)e->fn->con[i->arg[0].val].bits.i, 1, e);
		else
			fprintf(f, "\tsub\tsp, sp, %s\n", reg(i->arg[0]));
		if (!req(i->to, R))
			fprintf(f, "\tmov\t%s, sp\n", reg(i->to));
		(void)rd;
		break;
	case Odbgloc:
		break;
	}
}

static void
framelayout(E *e)
{
	int *r;
	uint o, w;

	for (o=0, r=arm32_rclob; *r>=0; r++)
		o += 1 & (e->fn->reg >> *r);
	w = e->fn->slot + o;
	w += w & 1; /* the frame and the 8 saved bytes keep sp 8-aligned */
	e->padding = 4 * (w - e->fn->slot - o);
	e->frame = 4 * w;
	if (e->frame > 0x7fffffffull)
		codeerr(CFrameTooBig,
			"frame size %"PRIu64" exceeds the 32-bit limit", e->frame);
}

/* no-libc program entry, Linux EABI: sp points to argc, argv follows.
 * Calls the given entry symbol with argc/argv, then exit_group(result). */
void
arm32_emitstart(FILE *f, const char *sym)
{
	fputs(".syntax unified\n.arm\n.text\n.balign 4\n", f);
	fputs(".globl _start\n_start:\n", f);
	fprintf(f, "\tldr r0, [sp]\n");
	fprintf(f, "\tadd r1, sp, #4\n");
	fprintf(f, "\tbl %s\n", sym);
	fprintf(f, "\tmov r7, #248\n");	/* exit_group */
	fputs("\tsvc #0\n", f);
	fputs(".type _start, %function\n", f);
	fputs(".size _start, .-_start\n", f);
	fputs(".ltorg\n", f);
}

void
arm32_emitfn(Fn *fn, FILE *out)
{
	int *r;
	int lbl, c, n;
	uint64_t s;
	Blk *b, *t;
	Ins *i;
	E *e;

	if (fn->vararg)
		die("arm32: variadic functions are not supported yet");
	e = &(E){.f = out, .fn = fn};
	emitfnlnk(e->fn->name, &e->fn->lnk, e->f);
	fputs("\t.syntax unified\n\t.arm\n", e->f);
	if (gflag && e->fn->dbg)
		emitdbgloc(e->fn->dbg->line, DBG_COL1(e->fn->dbg, file), e->f);
	/* -g: .cfi directives -> .eh_frame, as on the other targets. The
	 * CFA is the caller's sp: fp + frame + 8 once fp is set up. */
	if (gflag)
		fputs("\t.cfi_startproc\n", e->f);
	framelayout(e);

	fputs("\tpush\t{fp, lr}\n", e->f);
	if (gflag)
		fputs("\t.cfi_def_cfa_offset 8\n"
		      "\t.cfi_offset lr, -4\n"
		      "\t.cfi_offset fp, -8\n", e->f);
	if (e->frame) {
		addimm("sp", "sp", e->frame, 1, e);
		if (gflag)
			fprintf(e->f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
				e->frame + 8);
	}
	fputs("\tmov\tfp, sp\n", e->f);
	if (gflag)
		fputs("\t.cfi_def_cfa_register fp\n", e->f);
	s = (e->frame - e->padding) / 4;
	for (r=arm32_rclob; *r>=0; r++)
		if (e->fn->reg & BIT(*r)) {
			s -= 1;
			i = &(Ins){.arg = {TMP(*r), SLOT(s)}};
			i->op = Ostorew;
			emitins(i, e);
		}

	for (lbl=0, b=e->fn->start; b; b=b->link) {
		if (lbl || b->npred > 1 || gflag)
			fprintf(e->f, "%s%d:\n", T.asloc, id0+b->id);
		emit_blk = b;
		for (i=b->ins; i!=&b->ins[b->nins]; i++) {
			emitins(i, e);
			if (e->pend) {
				e->since += 32;
				if (e->since > 3500) {
					/* flush the literal pool here */
					fprintf(e->f, "\tb\t1f\n\t.ltorg\n1:\n");
					e->pend = 0;
				}
			}
		}
		lbl = 1;
		switch (b->jmp.type) {
		case Jswitch:
			/* the dispatch is the Oswitch instruction */
			break;
		case Jhlt:
			fprintf(e->f, "\t.inst\t0xe7f000f0\n"); /* udf */
			break;
		case Jret0:
			if (gflag)
				fputs("\t.cfi_remember_state\n", e->f);
			s = (e->frame - e->padding) / 4;
			for (r=arm32_rclob; *r>=0; r++)
				if (e->fn->reg & BIT(*r)) {
					s -= 1;
					i = &(Ins){Oload, Kw, TMP(*r), {SLOT(s)}, NULL, {NULL, NULL}};
					emitins(i, e);
				}
			if (e->fn->dynalloc)
				fputs("\tmov\tsp, fp\n", e->f);
			if (e->frame)
				addimm("sp", "sp", e->frame, 0, e);
			if (gflag)
				fputs("\t.cfi_def_cfa sp, 8\n", e->f);
			fputs("\tpop\t{fp, lr}\n", e->f);
			if (gflag)
				fputs("\t.cfi_def_cfa_offset 0\n"
				      "\t.cfi_restore fp\n"
				      "\t.cfi_restore lr\n", e->f);
			fputs("\tbx\tlr\n", e->f);
			if (gflag)
				fputs("\t.cfi_restore_state\n", e->f);
			break;
		case Jjmp:
		Jmp:
			if (b->s1 != b->link)
				fprintf(e->f,
					"\tb\t%s%d\n",
					T.asloc, id0+b->s1->id
				);
			else
				lbl = 0;
			break;
		default:
			c = b->jmp.type - Jjf;
			if (c < 0 || c > NCmp)
				die("unhandled jump %d", b->jmp.type);
			if (b->link == b->s2) {
				t = b->s1;
				b->s1 = b->s2;
				b->s2 = t;
				n = 0;
			} else
				n = 1;
			fprintf(e->f,
				"\tb%s\t%s%d\n",
				ctoa[c][n], T.asloc, id0+b->s2->id
			);
			goto Jmp;
		}
	}
	fputs("\t.ltorg\n", e->f);
	id0 += e->fn->nblk;
	T.emitdwarf(fn, out);
	elf_emitfnfin(fn->name, out);
}

void
arm32_emitdwarf(Fn *fn, FILE *f)
{
	(void)fn;
	(void)f;
}
