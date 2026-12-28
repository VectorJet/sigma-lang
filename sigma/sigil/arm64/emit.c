#include "all.h"
#include <ctype.h>
#include "../dwarf.h"

typedef struct E E;

struct E {
	FILE *f;
	Fn *fn;
	uint64_t frame;
	int frameless;  /* no frame record: a leaf, or only tail calls */
	Blk *save;      /* shrink-wrapped: the block that sets the frame up */
	int bare;       /* the block being emitted runs with no frame */
	uint padding;
	/* book 29.12 store->load forwarding: the last emitted machine insn,
	 * when it was `str <val>, [<base>]` with both operands registers.
	 * psz == 0 means nothing pending; a load from the same base that
	 * immediately follows is replaced by `mov <d>, <val>`. */
	Ref pval;
	Ref pbase;
	int psz;
};

#define CMP(X) \
	X(Cieq,       "eq", "ne") \
	X(Cine,       "ne", "eq") \
	X(Cisge,      "ge", "lt") \
	X(Cisgt,      "gt", "le") \
	X(Cisle,      "le", "gt") \
	X(Cislt,      "lt", "ge") \
	X(Ciuge,      "cs", "cc") \
	X(Ciugt,      "hi", "ls") \
	X(Ciule,      "ls", "hi") \
	X(Ciult,      "cc", "cs") \
	X(NCmpI+Cfeq, "eq", "ne") \
	X(NCmpI+Cfge, "ge", "lt") \
	X(NCmpI+Cfgt, "gt", "le") \
	X(NCmpI+Cfle, "ls", "hi") \
	X(NCmpI+Cflt, "mi", "pl") \
	X(NCmpI+Cfne, "ne", "eq") \
	X(NCmpI+Cfo,  "vc", "vs") \
	X(NCmpI+Cfuo, "vs", "vc")

static Omap omap[] = {
	{ Oadd,    Ki, "add %=, %0, %1" },
	{ Oadd,    Ka, "fadd %=, %0, %1" },
	{ Osub,    Ki, "sub %=, %0, %1" },
	{ Osub,    Ka, "fsub %=, %0, %1" },
	{ Oneg,    Ki, "neg %=, %0" },
	{ Oclz,    Ki, "clz %=, %0" },
	{ Octz,    Ki, "rbit %=, %0\n\tclz %=, %=" },
	{ Opopcnt, Kw, "fmov s31, %0\n\tcnt v31.8b, v31.8b\n\taddv b31, v31.8b\n\tfmov %=, s31" },
	{ Opopcnt, Kl, "fmov d31, %0\n\tcnt v31.8b, v31.8b\n\taddv b31, v31.8b\n\tfmov %=, d31" },
	{ Oneg,    Ka, "fneg %=, %0" },
	{ Oand,    Ki, "and %=, %0, %1" },
	{ Oandn,   Ki, "bic %=, %0, %1" },
	{ Oor,     Ki, "orr %=, %0, %1" },
	{ Oxor,    Ki, "eor %=, %0, %1" },
	{ Osar,    Ki, "asr %=, %0, %1" },
	{ Oshr,    Ki, "lsr %=, %0, %1" },
	{ Oshl,    Ki, "lsl %=, %0, %1" },
	{ Oror,    Ki, "ror %=, %0, %1" },
	{ Omul,    Ki, "mul %=, %0, %1" },
	{ Omul,    Ka, "fmul %=, %0, %1" },
	{ Oumulh,  Kl, "umulh %=, %0, %1" },
	{ Osmulh,  Kl, "smulh %=, %0, %1" },
	{ Oaddsl1, Ki, "add %=, %0, %1, lsl #1" },
	{ Oaddsl2, Ki, "add %=, %0, %1, lsl #2" },
	{ Oaddsl3, Ki, "add %=, %0, %1, lsl #3" },
	{ Oaddsl4, Ki, "add %=, %0, %1, lsl #4" },
	{ Odiv,    Ki, "sdiv %=, %0, %1" },
	{ Odiv,    Ka, "fdiv %=, %0, %1" },
	{ Oudiv,   Ki, "udiv %=, %0, %1" },
	{ Orem,    Ki, "sdiv %?, %0, %1\n\tmsub\t%=, %?, %1, %0" },
	{ Ourem,   Ki, "udiv %?, %0, %1\n\tmsub\t%=, %?, %1, %0" },
	{ Ocopy,   Ki, "mov %=, %0" },
	{ Ocopy,   Ka, "fmov %=, %0" },
	{ Oswap,   Ki, "mov %?, %0\n\tmov\t%0, %1\n\tmov\t%1, %?" },
	{ Oswap,   Ka, "fmov %?, %0\n\tfmov\t%0, %1\n\tfmov\t%1, %?" },
	{ Ostoreb, Kw, "strb %W0, %M1" },
	{ Ostoreh, Kw, "strh %W0, %M1" },
	{ Ostorew, Kw, "str %W0, %M1" },
	{ Ostorel, Kw, "str %L0, %M1" },
	{ Ostores, Kw, "str %S0, %M1" },
	{ Ostored, Kw, "str %D0, %M1" },
	{ Oprefetch, Kw, "prfm pldl1keep, %M0" },
	{ Oloadsb, Ki, "ldrsb %=, %M0" },
	{ Oloadub, Ki, "ldrb %W=, %M0" },
	{ Oloadsh, Ki, "ldrsh %=, %M0" },
	{ Oloaduh, Ki, "ldrh %W=, %M0" },
	{ Oloadsw, Kw, "ldr %=, %M0" },
	{ Oloadsw, Kl, "ldrsw %=, %M0" },
	{ Oloaduw, Ki, "ldr %W=, %M0" },
	{ Oload,   Ka, "ldr %=, %M0" },
	{ Oextsb,  Ki, "sxtb %=, %W0" },
	{ Oextub,  Ki, "uxtb %W=, %W0" },
	{ Oextsh,  Ki, "sxth %=, %W0" },
	{ Oextuh,  Ki, "uxth %W=, %W0" },
	{ Oextsw,  Ki, "sxtw %L=, %W0" },
	{ Oextuw,  Ki, "mov %W=, %W0" },
	{ Oexts,   Kd, "fcvt %=, %S0" },
	{ Otruncd, Ks, "fcvt %=, %D0" },
	{ Ofloor,  Ka, "frintm %=, %0" },
	{ Oceil,   Ka, "frintp %=, %0" },
	{ Oroundz, Ka, "frintz %=, %0" },
	{ Osqrt,   Ka, "fsqrt %=, %0" },
	{ Ofabs,   Ka, "fabs %=, %0" },
	{ Ocast,   Kw, "fmov %=, %S0" },
	{ Ocast,   Kl, "fmov %=, %D0" },
	{ Ocast,   Ks, "fmov %=, %W0" },
	{ Ocast,   Kd, "fmov %=, %L0" },
	{ Ostosi,  Ka, "fcvtzs %=, %S0" },
	{ Ostoui,  Ka, "fcvtzu %=, %S0" },
	{ Odtosi,  Ka, "fcvtzs %=, %D0" },
	{ Odtoui,  Ka, "fcvtzu %=, %D0" },
	{ Oswtof,  Ka, "scvtf %=, %W0" },
	{ Ouwtof,  Ka, "ucvtf %=, %W0" },
	{ Osltof,  Ka, "scvtf %=, %L0" },
	{ Oultof,  Ka, "ucvtf %=, %L0" },
	{ Ocall,   Kw, "blr %L0" },

	{ Oacmp,   Ki, "cmp %0, %1" },
	{ Oacmn,   Ki, "cmn %0, %1" },
	{ Oafcmp,  Ka, "fcmpe %0, %1" },

#define X(c, str, _) \
	{ Oflag+c, Ki, "cset %=, " str }, \
	{ Oxsel+c, Ki, "csel %=, %0, %1, " str }, \
	{ Oxsel+c, Ka, "fcsel %=, %0, %1, " str },
	CMP(X)
#undef X
	{ NOp, 0, 0 }
};

enum {
	V31 = 0x1fffffff,  /* local name for V31 */
	ZR  = 0x1ffffffe,  /* wzr/xzr: an integer store of constant 0 */
};

static char *
rname(int r, int k)
{
	static char buf[4];

	if (r == SP) {
		assert(k == Kl);
		sprintf(buf, "sp");
	}
	else if (r == ZR)
		sprintf(buf, k == Kw ? "wzr" : "xzr");
	else if (R0 <= r && r <= LR)
		switch (k) {
		default: die("invalid class");
		case Kw: sprintf(buf, "w%d", r-R0); break;
		case Kx:
		case Kl: sprintf(buf, "x%d", r-R0); break;
		}
	else if (V0 <= r && r <= V30)
		switch (k) {
		default: die("invalid class");
		case Ks: sprintf(buf, "s%d", r-V0); break;
		case Kx:
		case Kd: sprintf(buf, "d%d", r-V0); break;
		}
	else if (r == V31)
		switch (k) {
		default: die("invalid class");
		case Ks: sprintf(buf, "s31"); break;
		case Kd: sprintf(buf, "d31"); break;
		}
	else
		die("invalid register");
	return buf;
}

static uint64_t
slot(Ref r, E *e)
{
	int s;

	s = rsval(r);
	if (s == -1)
		return 16 + e->frame;
	if (s < 0) {
		if (e->fn->vararg && !T.apple)
			return 16 + e->frame + 192 - (s+2);
		else
			return 16 + e->frame - (s+2);
	} else
		return 16 + e->padding + 4 * s;
}

/* ── templates straight to the built-in assembler (emit_as) ───────────
 * The same walk over an omap template as emitf below, building the
 * statements as/as_arm64.c would parse from emitf's text. A template
 * with anything this does not know goes through text instead. */
void *a64_begin(const char *mn);
void a64_reg(void *p, int k, int n, int sp);
void a64_imm(void *p, int64_t v);
void a64_shift(void *p, int type, int amt);
int a64_cond(void *p, const char *name);
void a64_mem(void *p, int base, int hasoff, int64_t off);
void a64_memx(void *p, int base, int index, int sh);
void a64_insn(void *as, void *p);
void a64_drop(void);
void a64_sym(void *p, void *as, const char *name, int64_t off);
int a64_check(void *as, void *p, const char *line);

/* the class letter and number rname() would print for r, k */
static int
regof(int r, int k, int *cls, int *num, int *sp)
{
	*sp = 0;
	if (r == SP) {
		assert(k == Kl);
		*cls = 'x';
		*num = 31;
		*sp = 1;
		return 0;
	}
	if (r == ZR) {
		*cls = k == Kw ? 'w' : 'x';
		*num = 31;
		return 0;
	}
	if (R0 <= r && r <= LR) {
		*num = r - R0;
		switch (k) {
		default: die("invalid class");
		case Kw: *cls = 'w'; return 0;
		case Kx:
		case Kl: *cls = 'x'; return 0;
		}
	}
	if (V0 <= r && r <= V30) {
		*num = r - V0;
		switch (k) {
		default: die("invalid class");
		case Ks: *cls = 's'; return 0;
		case Kx:
		case Kd: *cls = 'd'; return 0;
		}
	}
	if (r == V31) {
		*num = 31;
		switch (k) {
		default: die("invalid class");
		case Ks: *cls = 's'; return 0;
		case Kd: *cls = 'd'; return 0;
		}
	}
	die("invalid register");
	return -1;
}

static void
dreg(void *p, int r, int k)
{
	int cls, num, sp;

	regof(r, k, &cls, &num, &sp);
	a64_reg(p, cls, num, sp);
}

static uint64_t slot(Ref, E *);
static uint64_t slotmemoff(Ref, E *);
static void emitf_text(char *s, Ins *i, E *e);

static int as_check = -1; /* SIGIL_AS_CHECK */

/* hand a statement built at a printing site to emit_as; with
 * SIGIL_AS_CHECK it must be what the text it replaces parses to */
static void
dcommit(void *p, const char *fmt, ...)
{
	if (as_check < 0)
		as_check = getenv("SIGIL_AS_CHECK") != 0;
	if (as_check) {
		char t[512];
		va_list ap;
		va_start(ap, fmt);
		vsnprintf(t, sizeof t, fmt, ap);
		va_end(ap);
		if (a64_check(emit_as->as, p, t))
			die("SIGIL_AS_CHECK: '%s' built differently", t);
	}
	emit_sync();
	a64_insn(emit_as->as, p);
}

/* 0 when the template went to emit_as, -1 to print it instead */
static int
emitf_direct(char *s, Ins *i, E *e)
{
	void *ins[4];
	int nins = 0, j, k, c;
	Ref r;
	Con *pc;
	uint64_t n;
	char mn[16], lit[16];
	int ml;
	char *s0 = s;

	for (;;) {
		void *p;

		/* the mnemonic */
		ml = 0;
		while (*s && *s != ' ' && *s != '\t' && *s != '\n') {
			if (ml == (int)sizeof mn - 1)
				goto fail;
			mn[ml++] = *s++;
		}
		mn[ml] = 0;
		if (!ml || nins == 4)
			goto fail;
		p = ins[nins++] = a64_begin(mn);
		while (*s == ' ' || *s == '\t')
			s++;
		/* the operands */
		while (*s && *s != '\n') {
			k = i->cls;
			if (*s != '%') {
				/* a literal: a shift, a condition, or sp */
				int ll = 0;
				while (*s && *s != ',' && *s != '\n') {
					if (ll == (int)sizeof lit - 1)
						goto fail;
					lit[ll++] = *s++;
				}
				lit[ll] = 0;
				if (!strncmp(lit, "lsl #", 5) || !strncmp(lit, "lsr #", 5)
				|| !strncmp(lit, "asr #", 5) || !strncmp(lit, "ror #", 5)) {
					int sht = lit[0] == 'r' ? 3 : lit[0] == 'a' ? 2
						: lit[2] == 'r' ? 1 : 0;
					char *ep = 0;
					long amt = strtol(lit + 5, &ep, 10);
					if (ep == lit + 5 || *ep || amt < 0 || amt >= 64)
						goto fail;
					a64_shift(p, sht, (int)amt);
				} else if (!strcmp(lit, "sp"))
					a64_reg(p, 'x', 31, 1);
				else if (!strcmp(lit, "pldl1keep"))
					; /* the only kind of prfm */
				else if (a64_cond(p, lit))
					goto fail;
			} else {
				s++;
			Switch:
				switch ((c = *s++)) {
				default:
					goto fail;
				case 'W': k = Kw; goto Switch;
				case 'L': k = Kl; goto Switch;
				case 'S': k = Ks; goto Switch;
				case 'D': k = Kd; goto Switch;
				case '?':
					dreg(p, KBASE(k) == 0 ? IP1 : V31, k);
					break;
				case '=':
				case '0':
					r = c == '=' ? i->to : i->arg[0];
					assert(isreg(r) || req(r, TMP(V31)) || req(r, TMP(ZR)));
					dreg(p, r.val, k);
					break;
				case '1':
					r = i->arg[1];
					switch (rtype(r)) {
					default:
						die("invalid second argument");
					case RTmp:
						assert(isreg(r));
						dreg(p, r.val, k);
						break;
					case RCon:
						pc = &e->fn->con[r.val];
						n = pc->bits.i;
						assert(pc->type == CBits);
						/* as the text emitter: a w operation sees
						 * the constant's low 32 bits, as isel's
						 * imm() judged it (sub w, -4294967295 is
						 * sub w, #1) */
						if (k == Kw && i->op != Oand && i->op != Oor
						&& i->op != Oxor)
							n = (int32_t)n;
						if (i->op == Oand || i->op == Oor || i->op == Oxor) {
							if (k == Kw)
								n = (uint32_t)n;
							assert(arm64_logimm(n, k));
							a64_imm(p, (int64_t)n);
						} else if (n >> 24) {
							assert(arm64_logimm(n, k));
							a64_imm(p, (int64_t)n);
						} else if (n & 0xfff000) {
							assert(!(n & ~0xfff000ull));
							a64_imm(p, (int64_t)(n >> 12));
							a64_shift(p, 0, 12);
						} else {
							assert(!(n & ~0xfffull));
							a64_imm(p, (int64_t)n);
						}
						break;
					}
					break;
				case 'M':
					c = *s++;
					assert(c == '0' || c == '1' || c == '=');
					r = c == '=' ? i->to : i->arg[c - '0'];
					switch (rtype(r)) {
					default:
						die("todo (arm emit): unhandled ref");
					case RTmp: {
						int cls, num, sp;
						assert(isreg(r));
						regof(r.val, Kl, &cls, &num, &sp);
						a64_mem(p, num, 0, 0);
						break;
					}
					case RMem: {
						Mem *mm = &e->fn->mem[r.val];
						int cls, num, sp, inum;
						if (rtype(mm->base) == RSlot) {
							a64_mem(p, 29, 1, (int64_t)slotmemoff(r, e));
							break;
						}
						assert(isreg(mm->base));
						regof(mm->base.val, Kl, &cls, &num, &sp);
						if (!req(mm->index, R)) {
							assert(isreg(mm->index));
							regof(mm->index.val, Kl, &cls, &inum, &sp);
							a64_memx(p, num, inum, mm->scale);
						} else
							a64_mem(p, num, 1, mm->offset.bits.i);
						break;
					}
					case RSlot: {
						uint64_t off = slot(r, e);
						int asz = 1;
						switch (i->op) {
						case Ostoreh: case Oloadsh: case Oloaduh: asz = 2; break;
						case Ostorew: case Oloadsw: case Oloaduw:
						case Ostores:                asz = 4; break;
						case Ostorel: case Ostored: asz = 8; break;
						case Oload: asz = KWIDE(i->cls) ? 8 : 4; break;
						default: break;
						}
						/* C083 — AArch64 requires aligned load/store offsets */
						if (asz > 1 && off % asz != 0)
							codeerr(CUnalignedMem,
								"unaligned %d-byte %s at frame offset %"PRIu64,
								asz, isstore(i->op) ? "store" : "load", off);
						a64_mem(p, 29, 1, (int64_t)off);
						break;
					}
					}
					break;
				}
			}
			if (*s == ',') {
				s++;
				while (*s == ' ')
					s++;
			} else if (*s && *s != '\n')
				goto fail;
		}
		if (!*s)
			break;
		s++;              /* the newline */
		while (*s == '\t')
			s++;
	}
	if (as_check < 0)
		as_check = getenv("SIGIL_AS_CHECK") != 0;
	if (as_check) {
		/* the text emitf prints, parsed, must be what was built */
		char *buf = 0, *l, *nl;
		size_t len = 0;
		FILE *saved = e->f, *mf = open_memstream(&buf, &len);
		if (!mf)
			die("SIGIL_AS_CHECK: memstream");
		e->f = mf;
		emitf_text(s0, i, e);
		e->f = saved;
		fclose(mf);
		for (j = 0, l = buf; l && *l; j++, l = nl) {
			nl = strchr(l, '\n');
			if (nl)
				*nl++ = 0;
			if (j >= nins || a64_check(emit_as->as, ins[j], l))
				die("SIGIL_AS_CHECK: '%s' (template '%s') built differently", l, s0);
		}
		if (j != nins)
			die("SIGIL_AS_CHECK: template '%s' built %d statements, printed %d", s0, nins, j);
		free(buf);
	}
	emit_sync();
	for (j = 0; j < nins; j++)
		a64_insn(emit_as->as, ins[j]);
	return 0;
fail:
	a64_drop();
	return -1;
}

static void
emitf(char *s, Ins *i, E *e)
{
	if (emit_as && emitf_direct(s, i, e) == 0)
		return;
	emitf_text(s, i, e);
}

static void
emitf_text(char *s, Ins *i, E *e)
{
	Ref r;
	int k, c;
	Con *pc;
	uint64_t n;
	uint sp;

	fputc('\t', e->f);

	sp = 0;
	for (;;) {
		k = i->cls;
		while ((c = *s++) != '%')
			if (c == ' ' && !sp) {
				fputc('\t', e->f);
				sp = 1;
			} else if (!c) {
				fputc('\n', e->f);
				return;
			} else
				fputc(c, e->f);
	Switch:
		switch ((c = *s++)) {
		default:
			die("invalid escape");
		case 'W':
			k = Kw;
			goto Switch;
		case 'L':
			k = Kl;
			goto Switch;
		case 'S':
			k = Ks;
			goto Switch;
		case 'D':
			k = Kd;
			goto Switch;
		case '?':
			if (KBASE(k) == 0)
				fputs(rname(IP1, k), e->f);
			else
				fputs(rname(V31, k), e->f);
			break;
		case '=':
		case '0':
			r = c == '=' ? i->to : i->arg[0];
			assert(isreg(r) || req(r, TMP(V31)) || req(r, TMP(ZR)));
			fputs(rname(r.val, k), e->f);
			break;
		case '1':
			r = i->arg[1];
			switch (rtype(r)) {
			default:
				die("invalid second argument");
			case RTmp:
				assert(isreg(r));
				fputs(rname(r.val, k), e->f);
				break;
			case RCon:
				pc = &e->fn->con[r.val];
				n = pc->bits.i;
				assert(pc->type == CBits);
				/* a w operation sees its constant's low 32 bits:
				 * isel's imm() judged it that way (ceqw x,
				 * 4294967296 compares with 0) */
				if (k == Kw && i->op != Oand && i->op != Oor
				&& i->op != Oxor)
					n = (int32_t)n;
				if (i->op == Oand || i->op == Oor || i->op == Oxor) {
					/* logical immediates are bit patterns */
					if (k == Kw)
						n = (uint32_t)n;
					assert(arm64_logimm(n, k));
					fprintf(e->f, "#%"PRIu64, n);
				} else if (n >> 24) {
					assert(arm64_logimm(n, k));
					fprintf(e->f, "#%"PRIu64, n);
				} else if (n & 0xfff000) {
					assert(!(n & ~0xfff000ull));
					fprintf(e->f, "#%"PRIu64", lsl #12",
						n>>12);
				} else {
					assert(!(n & ~0xfffull));
					fprintf(e->f, "#%"PRIu64, n);
				}
				break;
			}
			break;
		case 'M':
			c = *s++;
			assert(c == '0' || c == '1' || c == '=');
			r = c == '=' ? i->to : i->arg[c - '0'];
			switch (rtype(r)) {
			default:
				die("todo (arm emit): unhandled ref");
			case RTmp:
				assert(isreg(r));
				fprintf(e->f, "[%s]", rname(r.val, Kl));
				break;
			case RMem: {
				Mem *mm = &e->fn->mem[r.val];
				if (rtype(mm->base) == RSlot) {
					fprintf(e->f, "[x29, %"PRIu64"]", slotmemoff(r, e));
					break;
				}
				assert(isreg(mm->base));
				if (!req(mm->index, R)) {
					assert(isreg(mm->index));
					/* rname() returns a static buffer */
					fprintf(e->f, "[%s, ", rname(mm->base.val, Kl));
					fputs(rname(mm->index.val, Kl), e->f);
					if (mm->scale)
						fprintf(e->f, ", lsl #%d", mm->scale);
					fputc(']', e->f);
				} else
					fprintf(e->f, "[%s, #%"PRIi64"]",
						rname(mm->base.val, Kl),
						mm->offset.bits.i);
				break;
			}
		case RSlot: {
			uint64_t off = slot(r, e);
			int asz = 1;
			switch (i->op) {
			case Ostoreh: case Oloadsh: case Oloaduh: asz = 2; break;
			case Ostorew: case Oloadsw: case Oloaduw:
			case Ostores:                asz = 4; break;
			case Ostorel: case Ostored: asz = 8; break;
			/* the generic load/store is as wide as its class: a spilled
			 * 32-bit value (a bool, an i32) is a 4-byte access */
			case Oload: asz = KWIDE(i->cls) ? 8 : 4; break;
			default: break;
			}
			/* C083 — AArch64 requires aligned load/store offsets */
			if (asz > 1 && off % asz != 0)
				codeerr(CUnalignedMem,
					"unaligned %d-byte %s at frame offset %"PRIu64,
					asz, isstore(i->op) ? "store" : "load", off);
			fprintf(e->f, "[x29, %"PRIu64"]", off);
			break;
		}
			}
			break;
		}
	}
}

void a64_symlo12(void *p, const char *name, int64_t off);

/* a name as_expr reads as one symbol: letters, digits, _ . $, not a
 * leading digit, and not spelled like a register or condition (those
 * parse differently as a :lo12: operand and as an adrp target) */
static int
plainsym(const char *l)
{
	const char *q;

	if (!*l || isdigit((unsigned char)*l))
		return 0;
	for (q = l; *q; q++)
		if (!isalnum((unsigned char)*q) && *q != '_' && *q != '.' && *q != '$')
			return 0;
	if (q - l <= 4 && (strchr("xwvbhsdq", l[0]) || !strcmp(l, "sp")
	|| !strcmp(l, "fp") || !strcmp(l, "lr") || !strcmp(l, "xzr") || !strcmp(l, "wzr")))
		return 0;
	if (q - l == 2)
		return 0; /* a condition (eq, ne, ...) */
	return 1;
}

/* the number of an x register named rn ("x3") */
static int
rnum_x(const char *rn)
{
	return atoi(rn + 1);
}

static void
loadaddr(Con *c, char *rn, E *e)
{
	char *p, *l, *s;

	switch (c->sym.type) {
	default:
		die("unreachable");
	case SGlo:
		if (T.apple)
			s = "\tadrp\tR, S@pageO\n"
			    "\tadd\tR, R, S@pageoffO\n";
		else if (smallimage)
			s = "\tadr\tR, SO\n";
		else
			s = "\tadrp\tR, SO\n"
			    "\tadd\tR, R, #:lo12:SO\n";
		break;
	case SExtThr:
		if (!T.apple) {
			/* initial-exec TLS: the thread-pointer offset comes
			 * from the GOT (-fpic, a variable defined elsewhere);
			 * T is a scratch register other than R */
			assert(!c->bits.i);
			s = "\tadrp\tR, :gottprel:S\n"
			    "\tldr\tR, [R, #:gottprel_lo12:S]\n"
			    "\tmrs\tT, tpidr_el0\n"
			    "\tadd\tR, R, T\n";
			break;
		}
		/* fall through */
	case SThr:
		if (T.apple)
			s = "\tadrp\tR, S@tlvppage\n"
			    "\tldr\tR, [R, S@tlvppageoff]\n";
		else
			s = "\tmrs\tR, tpidr_el0\n"
			    "\tadd\tR, R, #:tprel_hi12:SO, lsl #12\n"
			    "\tadd\tR, R, #:tprel_lo12_nc:SO\n";
		break;
	case SExt:
		assert(c->bits.i == 0);
		if (T.apple)
			s = "\tadrp\tR, S@gotpage\n"
			    "\tldr\tR, [R, S@gotpageoff]\n";
		else
			s = "\tadrp\tR, :got:S\n"
			    "\tldr\tR, [R, #:got_lo12:S]\n";
		break;
	}

	l = str(c->sym.id);
	p = l[0] == '"' ? "" : T.assym;
	/* the ELF adrp/add pair, built for emit_as when the name is a plain
	 * one (what as_expr reads as one symbol) */
	if (emit_as && c->sym.type == SGlo && !T.apple && !smallimage
	&& !*p && plainsym(l)) {
		void *q = a64_begin("adrp");
		a64_reg(q, 'x', rnum_x(rn), 0);
		a64_sym(q, emit_as->as, l, c->bits.i);
		if (c->bits.i)
			dcommit(q, "\tadrp\t%s, %s+%"PRIi64, rn, l, c->bits.i);
		else
			dcommit(q, "\tadrp\t%s, %s", rn, l);
		q = a64_begin("add");
		a64_reg(q, 'x', rnum_x(rn), 0);
		a64_reg(q, 'x', rnum_x(rn), 0);
		a64_symlo12(q, l, c->bits.i);
		if (c->bits.i)
			dcommit(q, "\tadd\t%s, %s, #:lo12:%s+%"PRIi64, rn, rn, l, c->bits.i);
		else
			dcommit(q, "\tadd\t%s, %s, #:lo12:%s", rn, rn, l);
		return;
	}
	for (; *s; s++)
		switch (*s) {
		default:
			fputc(*s, e->f);
			break;
		case 'R':
			fputs(rn, e->f);
			break;
		case 'T':
			fputs(strcmp(rn, "x16") ? "x16" : "x17", e->f);
			break;
		case 'S':
			fputs(p, e->f);
			fputs(l, e->f);
			break;
		case 'O':
			if (c->bits.i)
				/* todo, handle large offsets */
				fprintf(e->f, "+%"PRIi64, c->bits.i);
			break;
		}
}

static void
loadcon(Con *c, int r, int k, E *e)
{
	char *rn;
	int64_t n;
	int w, sh;

	w = KWIDE(k);
	rn = rname(r, k);
	n = c->bits.i;
	if (c->type == CAddr) {
		rn = rname(r, Kl);
		loadaddr(c, rn, e);
		return;
	}
	assert(c->type == CBits);
	if (!w)
		n = (int32_t)n;
	if (emit_as) {
		void *p;
		if ((n | 0xffff) == -1 || arm64_logimm(n, k)) {
			p = a64_begin("mov");
			dreg(p, r, k);
			a64_imm(p, n);
			dcommit(p, "\tmov\t%s, #%"PRIi64, rn, n);
			return;
		}
		p = a64_begin("mov");
		dreg(p, r, k);
		a64_imm(p, (int)(n & 0xffff));
		dcommit(p, "\tmov\t%s, #%d", rn, (int)(n & 0xffff));
		for (sh=16; n>>=16; sh+=16) {
			if ((!w && sh == 32) || sh == 64)
				break;
			p = a64_begin("movk");
			dreg(p, r, k);
			a64_imm(p, (uint)(n & 0xffff));
			a64_shift(p, 0, sh);
			dcommit(p, "\tmovk\t%s, #0x%x, lsl #%d", rn, (uint)(n & 0xffff), sh);
		}
		return;
	}
	if ((n | 0xffff) == -1 || arm64_logimm(n, k)) {
		fprintf(e->f, "\tmov\t%s, #%"PRIi64"\n", rn, n);
	} else {
		fprintf(e->f, "\tmov\t%s, #%d\n",
			rn, (int)(n & 0xffff));
		for (sh=16; n>>=16; sh+=16) {
			if ((!w && sh == 32) || sh == 64)
				break;
			fprintf(e->f, "\tmovk\t%s, #0x%x, lsl #%d\n",
				rn, (uint)(n & 0xffff), sh);
		}
	}
}

void a64_fimm(void *p, double v);
int a64_fpimm8(double);

/* an fp constant isel left in a copy (arm64_fpcon): fmov from zr or
 * fmov #imm8 */
static void
fpcon(Con *c, int r, int k, E *e)
{
	double v;
	int zero;
	char *rn, buf[40];

	rn = rname(r, k);
	zero = k == Kd ? c->bits.i == 0 : (uint32_t)c->bits.i == 0;
	v = k == Kd ? c->bits.d : c->bits.s;
	if (emit_as) {
		void *p = a64_begin("fmov");
		dreg(p, r, k);
		if (zero) {
			a64_reg(p, k == Kd ? 'x' : 'w', 31, 0);
			dcommit(p, "\tfmov\t%s, %s", rn, k == Kd ? "xzr" : "wzr");
		} else {
			snprintf(buf, sizeof buf, "%#.9g", v);
			a64_fimm(p, v);
			dcommit(p, "\tfmov\t%s, #%s", rn, buf);
		}
		return;
	}
	if (zero)
		fprintf(e->f, "\tfmov\t%s, %s\n", rn, k == Kd ? "xzr" : "wzr");
	else
		fprintf(e->f, "\tfmov\t%s, #%#.9g\n", rn, v);
}

static void emitins(Ins *, E *);
static Blk *emit_blk; /* the block being emitted */
static int id0; /* block label base of the current function */

/* A limb add/sub followed by an unsigned comparison to recover carry or
 * borrow can use the arithmetic instruction's own NZCV flags.  Match only
 * the exact same-block compare + flag-result shape; copies between the
 * compare and cset do not modify flags on AArch64. */
static int
widecarry(Ins *i, Ins *end, Ins **cmp, Ins **flag)
{
	Ins *p, *q;

	if ((i->op != Oadd && i->op != Osub) || i->cls != Kl)
		return 0;
	/* the fused adds/subs below names both operands as registers: an
	 * immediate operand (x + 1 < 1) would print a constant's index as a
	 * register number */
	if (rtype(i->arg[0]) != RTmp || rtype(i->arg[1]) != RTmp)
		return 0;
	for (p=i+1; p<end && (p->op == Onop || p->op == Odbgloc); p++)
		;
	if (p == end || p->op != Oacmp || p->cls != Kl)
		return 0;
	/* operands are registers by now: a compare naming the register the
	 * add/sub just wrote reads the result, not the operand that was in
	 * it (x0 = x0 - x1; x0 <u x1 is s < c, not the borrow b < c) */
	if (i->op == Oadd) {
		if (!req(p->arg[0], i->to)
		|| (!req(p->arg[1], i->arg[0])
		 && !req(p->arg[1], i->arg[1]))
		|| req(p->arg[1], i->to))
			return 0;
	} else if (!req(p->arg[0], i->arg[0])
	        || !req(p->arg[1], i->arg[1])
	        || req(i->to, i->arg[0]) || req(i->to, i->arg[1]))
		return 0;
	for (q=p+1; q<end
	&& (q->op == Onop || q->op == Odbgloc || q->op == Ocopy); q++)
		;
	if (q == end || q->op != Oflag+Ciult || q->cls != Kw)
		return 0;
	*cmp = p;
	*flag = q;
	return 1;
}

/* the frame offset of a slot-based memory operand */
static uint64_t
slotmemoff(Ref r, E *e)
{
	Mem *m = &e->fn->mem[r.val];

	return slot(m->base, e) + m->offset.bits.i;
}

/* reg = x29 + off */
static void
addrx29(int reg, uint64_t s, E *e)
{
	char *rn = rname(reg, Kl);

	if (s <= 4095)
		fprintf(e->f, "\tadd\t%s, x29, #%"PRIu64"\n", rn, s);
	else if (s <= 65535)
		fprintf(e->f, "\tmov\t%s, #%"PRIu64"\n\tadd\t%s, x29, %s\n",
			rn, s, rn, rn);
	else
		fprintf(e->f, "\tmov\t%s, #%"PRIu64"\n"
			"\tmovk\t%s, #%"PRIu64", lsl #16\n"
			"\tadd\t%s, x29, %s\n",
			rn, s & 0xFFFF, rn, s >> 16, rn, rn);
}

static int
fixarg(Ref *pr, int sz, int t, E *e)
{
	Ins *i;
	Ref r;
	uint64_t s;

	r = *pr;
	if (rtype(r) == RMem && rtype(e->fn->mem[r.val].base) == RSlot) {
		/* [x29, #o] when it encodes (scaled, or ldur/stur) */
		s = slotmemoff(r, e);
		if ((s % sz == 0 && s / sz <= 4095) || s <= 255)
			return 0;
		if (t < 0)
			return 1;
		addrx29(t, s, e);
		*pr = TMP(t);
		return 0;
	}
	if (rtype(r) == RSlot) {
		s = slot(r, e);
		if (s > sz * 4095u) {
			if (t < 0)
				return 1;
			i = &(Ins){Oaddr, Kl, TMP(t), {r}, NULL, {NULL, NULL}};
			emitins(i, e);
			*pr = TMP(t);
		}
	}
	return 0;
}

/* 128-bit NEON (ops.h q*; book 29.15). Vector temps are Kd-class and own
 * a whole v register; isqtmp()/vslot mark them for spills. */
static void emitf(char *, Ins *, E *);

/* A run of integer swaps of one class (the allocator's parallel moves
 * break a cycle of n registers into n-1 swaps, 3 movs each through ip1):
 * emit the permutation the run makes, a cycle as n+1 movs through ip1.
 * Returns the run's length, 0 when it is a single swap. */
static int
swaprot(Ins *i, Ins *e0, E *e)
{
	int src[NGPR+R0+1], seen[NGPR+R0+1], n, r, r0, x, k;
	Ins *j, in;

	if (KBASE(i->cls) != 0 || optlevel < 2 || skip("swaprot"))
		return 0;
	for (j=i; j<e0 && j->op == Oswap && j->cls == i->cls; j++)
		for (k=0; k<2; k++)
			if (!isreg(j->arg[k]) || j->arg[k].val < R0
			|| j->arg[k].val > R0 + NGPR - 1 || j->arg[k].val == IP1)
				goto End;
End:
	n = j - i;
	if (n < 2)
		return 0;
	for (r=0; r<=NGPR+R0; r++) {
		src[r] = r;
		seen[r] = 0;
	}
	for (j=i; j<i+n; j++) {
		x = src[j->arg[0].val];
		src[j->arg[0].val] = src[j->arg[1].val];
		src[j->arg[1].val] = x;
	}
	for (r0=0; r0<=NGPR+R0; r0++) {
		if (seen[r0] || src[r0] == r0)
			continue;
		in = (Ins){.op = Ocopy, .cls = i->cls, .to = TMP(IP1), .arg = {TMP(r0), R}};
		emitf("mov %=, %0", &in, e);
		for (r=r0; seen[r] = 1, src[r] != r0; r=src[r]) {
			in = (Ins){.op = Ocopy, .cls = i->cls, .to = TMP(r), .arg = {TMP(src[r]), R}};
			emitf("mov %=, %0", &in, e);
		}
		in = (Ins){.op = Ocopy, .cls = i->cls, .to = TMP(r), .arg = {TMP(IP1), R}};
		emitf("mov %=, %0", &in, e);
	}
	return n;
}

static int
vn(Ref r)
{
	assert(isreg(r) && r.val >= V0 && r.val <= V30);
	return r.val - V0;
}

/* a frame slot, or one plus a constant: its offset from x29 */
static int
slotoff(Ref r, E *e, uint64_t *off)
{
	if (rtype(r) == RSlot)
		*off = slot(r, e);
	else if (rtype(r) == RMem && rtype(e->fn->mem[r.val].base) == RSlot)
		*off = slotmemoff(r, e);
	else
		return 0;
	return 1;
}

/* the address of a 16-byte access at r: a register, [b, ...], or a stack
 * slot as [x29, #o] when that encodes (scaled, or ldur/stur), through x17
 * when not */
static char *
qaddr(Ref r, E *e)
{
	static char buf[32];
	uint64_t s;

	if (slotoff(r, e, &s)) {
		if ((s % 16 != 0 || s / 16 > 4095) && s > 255) {
			addrx29(IP1, s, e);
			return "[x17]";
		}
		snprintf(buf, sizeof buf, "[x29, #%d]", (int)s);
		return buf;
	}
	if (rtype(r) == RMem) {
		Mem *m = &e->fn->mem[r.val];
		if (!req(m->index, R)) {
			int n = snprintf(buf, sizeof buf, "[%s", rname(m->base.val, Kl));
			n += snprintf(buf+n, sizeof buf-n, ", %s", rname(m->index.val, Kl));
			if (m->scale)
				n += snprintf(buf+n, sizeof buf-n, ", lsl #%d", m->scale);
			snprintf(buf+n, sizeof buf-n, "]");
			return buf;
		}
		snprintf(buf, sizeof buf, "[%s, #%d]", rname(m->base.val, Kl),
			(int)m->offset.bits.i);
		return buf;
	}
	snprintf(buf, sizeof buf, "[%s]", rname(r.val, Kl));
	return buf;
}

/* the base register and offset of a q access address, or 0 */
static int
qbase(Ref r, E *e, int *base, int *off)
{
	Mem *m;
	uint64_t s;

	if (slotoff(r, e, &s)) {
		*base = FP;
		*off = s > 1 << 20 ? 1 << 20 : (int)s; /* too far for a pair */
		return 1;
	}
	if (isreg(r)) {
		*base = r.val;
		*off = 0;
		return 1;
	}
	if (rtype(r) != RMem)
		return 0;
	m = &e->fn->mem[r.val];
	if (!isreg(m->base) || !req(m->index, R) || m->offset.type != CBits)
		return 0;
	*base = m->base.val;
	*off = (int)m->offset.bits.i;
	return 1;
}

/* i, i+1: two 16-byte loads or stores of [b, #o] and [b, #o+16]: one
 * ldp/stp */
static int
qpair(Ins *i, Ins *end, E *e)
{
	int a, b0, b1, o0, o1, x, y, ld;

	if (end - i < 2 || (i->op != Oqld && i->op != Oqst) || i[1].op != i->op)
		return 0;
	ld = i->op == Oqld;
	a = ld ? 0 : 1;
	if (!qbase(i[0].arg[a], e, &b0, &o0) || !qbase(i[1].arg[a], e, &b1, &o1)
	|| b0 != b1 || o1 != o0 + 16 || (o0 & 15) || o0 < -1024 || o1 > 1008)
		return 0;
	x = ld ? (isreg(i[0].to) ? vn(i[0].to) : -1) : (isreg(i[0].arg[0]) ? vn(i[0].arg[0]) : -1);
	y = ld ? (isreg(i[1].to) ? vn(i[1].to) : -1) : (isreg(i[1].arg[0]) ? vn(i[1].arg[0]) : -1);
	if (x < 0 || y < 0 || (ld && x == y))
		return 0;
	e->psz = 0;
	if (o0)
		fprintf(e->f, "\t%s\tq%d, q%d, [%s, #%d]\n", ld ? "ldp" : "stp",
			x, y, rname(b0, Kl), o0);
	else
		fprintf(e->f, "\t%s\tq%d, q%d, [%s]\n", ld ? "ldp" : "stp",
			x, y, rname(b0, Kl));
	return 1;
}

/* dst = src, 128 bits; registers or 16-byte slots */
static void
qmove(Ref dst, Ref src, E *e)
{
	char *a;

	if (req(dst, src))
		return;
	if (isreg(dst) && isreg(src))
		fprintf(e->f, "\tmov\tv%d.16b, v%d.16b\n", vn(dst), vn(src));
	else if (isreg(dst)) {
		a = qaddr(src, e);
		fprintf(e->f, "\tldr\tq%d, %s\n", vn(dst), a);
	} else if (isreg(src)) {
		a = qaddr(dst, e);
		fprintf(e->f, "\tstr\tq%d, %s\n", vn(src), a);
	} else {
		a = qaddr(src, e);
		fprintf(e->f, "\tldr\tq31, %s\n", a);
		a = qaddr(dst, e);
		fprintf(e->f, "\tstr\tq31, %s\n", a);
	}
}

static const struct {
	short op;
	char *mn, *ar;
	char swap; /* operands reversed */
} qtab[] = {
	{ Oqaddb, "add", "16b", 0 }, { Oqaddh, "add", "8h", 0 },
	{ Oqaddw, "add", "4s", 0 },  { Oqaddl, "add", "2d", 0 },
	{ Oqsubb, "sub", "16b", 0 }, { Oqsubh, "sub", "8h", 0 },
	{ Oqsubw, "sub", "4s", 0 },  { Oqsubl, "sub", "2d", 0 },
	{ Oqmulh, "mul", "8h", 0 },  { Oqmulw, "mul", "4s", 0 },
	{ Oqand, "and", "16b", 0 },  { Oqor, "orr", "16b", 0 },
	{ Oqxor, "eor", "16b", 0 },
	{ Oqadds, "fadd", "4s", 0 }, { Oqaddd, "fadd", "2d", 0 },
	{ Oqsubs, "fsub", "4s", 0 }, { Oqsubd, "fsub", "2d", 0 },
	{ Oqmuls, "fmul", "4s", 0 }, { Oqmuld, "fmul", "2d", 0 },
	{ Oqdivs, "fdiv", "4s", 0 }, { Oqdivd, "fdiv", "2d", 0 },
	{ Oqcmpeqb, "cmeq", "16b", 0 }, { Oqcmpeqh, "cmeq", "8h", 0 },
	{ Oqcmpeqw, "cmeq", "4s", 0 },  { Oqcmpeql, "cmeq", "2d", 0 },
	{ Oqcmpgtb, "cmgt", "16b", 0 }, { Oqcmpgth, "cmgt", "8h", 0 },
	{ Oqcmpgtw, "cmgt", "4s", 0 },  { Oqcmpgtl, "cmgt", "2d", 0 },
	{ Oqceqs, "fcmeq", "4s", 0 }, { Oqceqd, "fcmeq", "2d", 0 },
	{ Oqclts, "fcmgt", "4s", 1 }, { Oqcltd, "fcmgt", "2d", 1 },
	{ Oqcles, "fcmge", "4s", 1 }, { Oqcled, "fcmge", "2d", 1 },
	{ Oqandn, "bic", "16b", 1 },  /* ~a & b = bic b, a */
	{ Oqsela, "and", "16b", 0 },  { Oqselb, "bic", "16b", 1 },
	{ Oqsel, "orr", "16b", 0 },
	{ Oqunpcklq, "zip1", "2d", 0 },
	{ Oqnar16, "uzp1", "16b", 0 }, { Oqnar32, "uzp1", "8h", 0 },
	{ Oqnar64, "uzp1", "4s", 0 },
	{ Oqzlo8, "zip1", "16b", 0 }, { Oqzlo16, "zip1", "8h", 0 },
	{ Oqzlo32, "zip1", "4s", 0 },
	{ Oqzhi8, "zip2", "16b", 0 }, { Oqzhi16, "zip2", "8h", 0 },
	{ Oqzhi32, "zip2", "4s", 0 },
	{ -1, 0, 0, 0 }
};

/* i: qsela, qselb, qsel left adjacent by register allocation: one
 * instruction for d = (a & m) | (~m & b), picked by which input d shares
 * a register with (bsl keeps the mask in d, bit/bif an input) */
static int
selfuse(Ins *i, Ins *end, E *e)
{
	int d, a, m, b;

	if (end - i < 3 || i[1].op != Oqselb || i[2].op != Oqsel
	|| !req(i[2].arg[0], i[0].to) || !req(i[2].arg[1], i[1].to))
		return 0;
	if (!isreg(i[0].arg[0]) || !isreg(i[0].arg[1]) || !isreg(i[1].arg[1])
	|| !req(i[0].arg[1], i[1].arg[0]) || !isreg(i[2].to))
		return 0;
	a = vn(i[0].arg[0]);
	m = vn(i[0].arg[1]);
	b = vn(i[1].arg[1]);
	d = vn(i[2].to);
	e->psz = 0;
	if (d == m)
		fprintf(e->f, "	bsl	v%d.16b, v%d.16b, v%d.16b\n", d, a, b);
	else if (d == b)
		fprintf(e->f, "	bit	v%d.16b, v%d.16b, v%d.16b\n", d, a, m);
	else if (d == a)
		fprintf(e->f, "	bif	v%d.16b, v%d.16b, v%d.16b\n", d, b, m);
	else
		fprintf(e->f, "	mov	v%d.16b, v%d.16b\n"
			"	bsl	v%d.16b, v%d.16b, v%d.16b\n", d, m, d, a, b);
	return 1;
}

static int
refreads(Ref a, Ref r, Fn *fn)
{
	Mem *m;

	if (req(a, r))
		return 1;
	if (rtype(a) == RMem) {
		m = &fn->mem[a.val];
		if (req(m->base, r) || req(m->index, r))
			return 1;
	}
	return 0;
}

/* m: a product isel put next to its add or sub (Ins.contract). The add to
 * print as a multiply-add in its place, or 0. Only copies and loads may sit
 * between them (a reload, a constant), and none that touches m's registers */
static Ins *
maddfind(Ins *m, Ins *end, E *e)
{
	Ins *i;
	int u, vec, sub;

	if (m->contract != MulFuse || !isreg(m->to)
	|| !isreg(m->arg[0]) || !isreg(m->arg[1]))
		return 0;
	vec = m->op != Omul;
	if (vec && !isqop(m->op))
		return 0;
	for (i=m+1; i<end && i<m+6; i++) {
		if (i->op == Onop || i->op == Odbgloc)
			continue;
		if (!refreads(i->arg[0], m->to, e->fn) && !refreads(i->arg[1], m->to, e->fn)) {
			if (i->op != Ocopy && !isload(i->op) && i->op != Oqld)
				return 0;
			if (req(i->to, m->to) || req(i->to, m->arg[0]) || req(i->to, m->arg[1]))
				return 0;
			continue;
		}
		if (i->cls != m->cls || !isreg(i->to)
		|| !isreg(i->arg[0]) || !isreg(i->arg[1]) || req(i->arg[0], i->arg[1]))
			return 0;
		u = req(i->arg[1], m->to);
		switch (i->op) {
		case Oadd: sub = 0; break;
		case Osub: sub = 1; break;
		case Oqadds: if (m->op != Oqmuls) return 0; sub = 0; break;
		case Oqsubs: if (m->op != Oqmuls) return 0; sub = 1; break;
		case Oqaddd: if (m->op != Oqmuld) return 0; sub = 0; break;
		case Oqsubd: if (m->op != Oqmuld) return 0; sub = 1; break;
		case Oqaddw: if (m->op != Oqmulw) return 0; sub = 0; break;
		case Oqsubw: if (m->op != Oqmulw) return 0; sub = 1; break;
		default: return 0;
		}
		if (vec != isqop(i->op))
			return 0;
		if (sub && !u && (vec || KBASE(i->cls) == 0))
			return 0;
		/* fmla adds into its destination: set from the addend first */
		if (vec && !req(i->to, i->arg[u^1])
		&& (req(i->to, m->arg[0]) || req(i->to, m->arg[1])))
			return 0;
		return i;
	}
	return 0;
}

/* i = m + c, i = c - m or (floats) i = m - c, as one instruction */
static void
maddemit(Ins *m, Ins *i, E *e)
{
	int u, sub, d, a;
	const char *mn, *ar;
	char rd[8], rn[8], rm[8];
	void *p;

	u = req(i->arg[1], m->to);
	e->psz = 0;
	if (isqop(i->op)) {
		sub = i->op == Oqsubs || i->op == Oqsubd || i->op == Oqsubw;
		ar = m->op == Oqmuld ? "2d" : "4s";
		mn = m->op == Oqmulw ? (sub ? "mls" : "mla") : (sub ? "fmls" : "fmla");
		d = vn(i->to);
		a = vn(i->arg[u^1]);
		if (d != a)
			fprintf(e->f, "\tmov\tv%d.16b, v%d.16b\n", d, a);
		fprintf(e->f, "\t%s\tv%d.%s, v%d.%s, v%d.%s\n", mn, d, ar,
			vn(m->arg[0]), ar, vn(m->arg[1]), ar);
		return;
	}
	sub = i->op == Osub;
	if (KBASE(i->cls) == 0)
		mn = sub ? "msub" : "madd";
	else
		mn = !sub ? "fmadd" : u ? "fmsub" : "fnmsub";
	strcpy(rd, rname(i->to.val, i->cls));
	strcpy(rn, rname(m->arg[0].val, i->cls));
	strcpy(rm, rname(m->arg[1].val, i->cls));
	if (emit_as) {
		p = a64_begin(mn);
		dreg(p, i->to.val, i->cls);
		dreg(p, m->arg[0].val, i->cls);
		dreg(p, m->arg[1].val, i->cls);
		dreg(p, i->arg[u^1].val, i->cls);
		dcommit(p, "\t%s\t%s, %s, %s, %s", mn, rd, rn, rm,
			rname(i->arg[u^1].val, i->cls));
	} else
		fprintf(e->f, "\t%s\t%s, %s, %s, %s\n", mn, rd, rn, rm,
			rname(i->arg[u^1].val, i->cls));
}

/* is register rd dead at i in b: written before it is read on every way on,
 * looked for in *left instructions and depth blocks at most */
static int
regdead(Fn *fn, Blk *b, Ins *i, Ref rd, int *left, int depth)
{
	for (; i < &b->ins[b->nins]; i++) {
		if (i->op == Onop || i->op == Odbgloc)
			continue;
		if (--*left < 0 || i->op == Ocall || i->op == Osyscall
		|| i->op == Oswap || i->op == Oswitch)
			return 0;
		if (refreads(i->arg[0], rd, fn) || refreads(i->arg[1], rd, fn))
			return 0;
		if (req(i->to, rd))
			return 1;
	}
	if (b->jmp.type == Jhlt)
		return 1;
	if (depth == 0 || !b->s1 || b->nsw || refreads(b->jmp.arg, rd, fn))
		return 0;
	return regdead(fn, b->s1, b->s1->ins, rd, left, depth - 1)
		&& (!b->s2 || regdead(fn, b->s2, b->s2->ins, rd, left, depth - 1));
}

/* shift/ror Rd, Rm, #k; and/orr/eor/add/sub Rd2, Rn, Rd  ->
 * op Rd2, Rn, Rm, sh #k (add and sub take no ror, sub only its second) */
static int
logshift(Ins *i, Ins *end, Blk *b, E *e)
{
	static const char *const shname[] = { "lsl", "lsr", "asr", "ror" };
	Ref rd, rm, rn, rd2;
	Con *c;
	const char *mn;
	uint64_t mask;
	int k, sht, bits, amt, wid, dead, arith, left;

	if (optlevel < 2 || end - i < 2)
		return 0;
	if (i[0].op != Oshl && i[0].op != Oshr && i[0].op != Osar && i[0].op != Oror)
		return 0;
	arith = i[1].op == Oadd || i[1].op == Osub;
	if (i[1].op != Oand && i[1].op != Oor && i[1].op != Oxor
	&& (!arith || i[0].op == Oror))
		return 0;
	k = i[0].cls;
	if (KBASE(k) != 0 || i[1].cls != k)
		return 0;
	if (rtype(i[0].arg[1]) != RCon)
		return 0;
	c = &e->fn->con[i[0].arg[1].val];
	if (c->type != CBits)
		return 0;
	bits = k == Kw ? 32 : 64;
	amt = (int)c->bits.i;
	if (amt <= 0 || amt >= bits)
		return 0;
	rd = i[0].to;
	rm = i[0].arg[0];
	rd2 = i[1].to;
	if (!isreg(rd) || !isreg(rm) || !isreg(rd2)
	|| req(rd, TMP(SP)) || req(rd, TMP(ZR))
	|| req(rm, TMP(SP)) || req(rm, TMP(ZR))
	|| req(rd2, TMP(SP)) || req(rd2, TMP(ZR)))
		return 0;
	/* the low bits of a right shift are a bit field: ubfx Rd, Rm, #k, #n */
	wid = 0;
	if (i[0].op == Oshr && i[1].op == Oand && req(i[1].arg[0], rd)
	&& rtype(i[1].arg[1]) == RCon && !skip("ubfx")) {
		c = &e->fn->con[i[1].arg[1].val];
		if (c->type != CBits)
			return 0;
		mask = k == Kw ? (uint32_t)c->bits.i : (uint64_t)c->bits.i;
		if (mask == 0 || (mask & (mask + 1)) != 0)
			return 0;
		while (wid < 64 && mask >> wid & 1)
			wid++;
		if (amt + wid > bits)
			return 0;
	}
	if (wid)
		rn = R;
	else if (req(i[1].arg[1], rd))
		rn = i[1].arg[0];
	else if (req(i[1].arg[0], rd) && i[1].op != Osub)
		rn = i[1].arg[1];
	else
		return 0;
	if (!wid && (!isreg(rn) || req(rn, rd) || req(rn, TMP(SP)) || req(rn, TMP(ZR))))
		return 0;
	/* an add or sub that shifts its operand, but for lsl by 4 or less, takes
	 * a cycle longer (Cortex-A78 and Neoverse guides), for rn too: not when
	 * rn is what the instruction before makes, which the chain waits for */
	if (arith && !(i[0].op == Oshl && amt <= 4) && !req(rn, rm)
	&& i > b->ins && req(i[-1].to, rn))
		return 0;
	dead = req(rd, rd2);
	if (!dead) {
		left = 48;
		dead = regdead(e->fn, b, i + 2, rd, &left, 3);
	}
	if (!dead)
		return 0;
	sht = i[0].op == Oshl ? 0 : i[0].op == Oshr ? 1 : i[0].op == Osar ? 2 : 3;
	mn = i[1].op == Oand ? "and" : i[1].op == Oor ? "orr"
		: i[1].op == Oxor ? "eor" : i[1].op == Oadd ? "add" : "sub";
	e->psz = 0;
	if (wid) {
		char sd[16], sm[16];
		strcpy(sd, rname(rd2.val, k));
		strcpy(sm, rname(rm.val, k));
		if (emit_as) {
			void *q = a64_begin("ubfx");
			dreg(q, rd2.val, k);
			dreg(q, rm.val, k);
			a64_imm(q, amt);
			a64_imm(q, wid);
			dcommit(q, "\tubfx\t%s, %s, #%d, #%d", sd, sm, amt, wid);
		} else
			fprintf(e->f, "\tubfx\t%s, %s, #%d, #%d\n", sd, sm, amt, wid);
	} else {
		char sd[16], sn[16], sm[16];
		strcpy(sd, rname(rd2.val, k));
		strcpy(sn, rname(rn.val, k));
		strcpy(sm, rname(rm.val, k));
		if (emit_as) {
			void *q = a64_begin(mn);
			dreg(q, rd2.val, k);
			dreg(q, rn.val, k);
			dreg(q, rm.val, k);
			a64_shift(q, sht, amt);
			dcommit(q, "\t%s\t%s, %s, %s, %s #%d",
				mn, sd, sn, sm, shname[sht], amt);
		} else
			fprintf(e->f, "\t%s\t%s, %s, %s, %s #%d\n",
				mn, sd, sn, sm, shname[sht], amt);
	}
	return 1;
}

static void
emitq(Ins *i, E *e)
{
	static char *sar[] = { "16b", "8h", "4s", "2d", "4s", "2d" };
	static char sel[] = "bhsdsd";
	int d, a, b, k, j, imm;
	char *ar;

	switch (i->op) {
	case Oqld:
		ar = qaddr(i->arg[0], e);
		fprintf(e->f, "\tldr\tq%d, %s\n", vn(i->to), ar);
		return;
	case Oqst:
		ar = qaddr(i->arg[1], e);
		fprintf(e->f, "\tstr\tq%d, %s\n", vn(i->arg[0]), ar);
		return;
	case Oqnot:
		fprintf(e->f, "\tmvn\tv%d.16b, v%d.16b\n", vn(i->to), vn(i->arg[0]));
		return;
	case Oqsumd:
		fprintf(e->f, "\tfaddp\td%d, v%d.2d\n", vn(i->to), vn(i->arg[0]));
		return;
	case Oqmuled:
		fprintf(e->f, "\tfmul\tv%d.2d, v%d.2d, v%d.d[0]\n", vn(i->to),
			vn(i->arg[0]), vn(i->arg[1]));
		return;
	case Oqmaxv:
	case Oqminv:
		fprintf(e->f, "\t%s\tb31, v%d.16b\n\tumov\t%s, v31.b[0]\n",
			i->op == Oqmaxv ? "umaxv" : "uminv", vn(i->arg[0]),
			rname(i->to.val, Kw));
		return;
	case Oqcnes:
	case Oqcned:
		ar = i->op == Oqcnes ? "4s" : "2d";
		fprintf(e->f, "\tfcmeq\tv%d.%s, v%d.%s, v%d.%s\n"
			"\tmvn\tv%d.16b, v%d.16b\n", vn(i->to), ar,
			vn(i->arg[0]), ar, vn(i->arg[1]), ar, vn(i->to), vn(i->to));
		return;
	case Oqshlv8: case Oqshlv16: case Oqshlv32: case Oqshlv64:
	case Oqshrv8: case Oqshrv16: case Oqshrv32: case Oqshrv64:
	case Oqsarv8: case Oqsarv16: case Oqsarv32: case Oqsarv64: {
		/* per-lane counts: ushl/sshl shift right on negative counts */
		static char *arv[] = { "16b", "8h", "4s", "2d" };
		int x = (i->op - Oqshlv8) % 4, kind = (i->op - Oqshlv8) / 4;
		int cnt = vn(i->arg[1]);
		if (kind) {
			fprintf(e->f, "\tneg\tv31.%s, v%d.%s\n", arv[x], cnt, arv[x]);
			cnt = 31;
		}
		fprintf(e->f, "\t%s\tv%d.%s, v%d.%s, v%d.%s\n",
			kind == 2 ? "sshl" : "ushl", vn(i->to), arv[x],
			vn(i->arg[0]), arv[x], cnt, arv[x]);
		return;
	}
	case Oqshlh: case Oqshlw: case Oqshll:
	case Oqshrh: case Oqshrw: case Oqshrl:
	case Oqsarh: case Oqsarw: {
		/* one count (arg[1]'s low lane) for every lane: dup it, negate
		 * it for a right shift (ushl/sshl shift right on negatives) */
		static char *ar3[] = { "8h", "4s", "2d" };
		static char el[] = "hsd";
		int x = i->op <= Oqshll ? i->op - Oqshlh : i->op <= Oqshrl
			? i->op - Oqshrh : i->op - Oqsarh;
		fprintf(e->f, "\tdup\tv31.%s, v%d.%c[0]\n", ar3[x],
			vn(i->arg[1]), el[x]);
		if (i->op >= Oqshrh)
			fprintf(e->f, "\tneg\tv31.%s, v31.%s\n", ar3[x], ar3[x]);
		fprintf(e->f, "\t%s\tv%d.%s, v%d.%s, v31.%s\n",
			i->op >= Oqsarh ? "sshl" : "ushl", vn(i->to), ar3[x],
			vn(i->arg[0]), ar3[x], ar3[x]);
		return;
	}
	}
	if (isqsplat(i->op)) {
		k = i->op - Oqsplatb;
		if (k >= 4)
			fprintf(e->f, "\tdup\tv%d.%s, v%d.%c[0]\n", vn(i->to),
				sar[k], vn(i->arg[0]), sel[k]);
		else
			fprintf(e->f, "\tdup\tv%d.%s, %s\n", vn(i->to), sar[k],
				rname(i->arg[0].val, k == 3 ? Kl : Kw));
		return;
	}
	if (isqext(i->op)) {
		k = i->op - Oqextb;
		j = (int)e->fn->con[i->arg[1].val].bits.i;
		if (k >= 4 && j == 0 && req(i->to, i->arg[0]))
			return; /* a scalar is lane 0 */
		if (k >= 4)
			fprintf(e->f, "\tdup\t%c%d, v%d.%c[%d]\n", sel[k] == 's'
				? 's' : 'd', i->to.val - V0, vn(i->arg[0]), sel[k], j);
		else
			fprintf(e->f, "\tumov\t%s, v%d.%c[%d]\n",
				rname(i->to.val, k == 3 ? Kl : Kw), vn(i->arg[0]),
				sel[k], j);
		return;
	}
	if (INRANGE(i->op, Oqins0, Oqins7)) {
		qmove(i->to, i->arg[0], e);
		fprintf(e->f, "\tmov\tv%d.h[%d], %s\n", vn(i->to), i->op - Oqins0,
			rname(i->arg[1].val, Kw));
		return;
	}
	if (i->op == Oqshuf) {
		/* pshufd: word j of the result is word imm[2j+1:2j] of a */
		imm = (int)e->fn->con[i->arg[1].val].bits.i;
		fprintf(e->f, "\tmov\tv31.16b, v%d.16b\n", vn(i->arg[0]));
		for (j = 0; j < 4; j++)
			fprintf(e->f, "\tmov\tv%d.s[%d], v31.s[%d]\n", vn(i->to), j,
				imm >> (2*j) & 3);
		return;
	}
	for (k = 0; qtab[k].op >= 0; k++)
		if (qtab[k].op == i->op) {
			d = vn(i->to);
			a = vn(i->arg[0]);
			b = vn(i->arg[1]);
			if (qtab[k].swap) {
				j = a;
				a = b;
				b = j;
			}
			ar = qtab[k].ar;
			fprintf(e->f, "\t%s\tv%d.%s, v%d.%s, v%d.%s\n", qtab[k].mn,
				d, ar, a, ar, b, ar);
			return;
		}
	die("arm64: no NEON form for %s", optab[i->op].name);
}

static void emitfv(char *, Ins *, void *);
static int selins(Ins *, void *);

static EmitHooks hooks = {
	.omap = omap,
	.syscall = "svc #0",  /* x8 the number, x0..x5 the args */
	.emitf = emitfv,
	.selins = selins,
};

static void
emitins(Ins *i, E *e)
{
	emitinsn(i, &hooks, e, e->f);
}

static void
emitfv(char *s, Ins *i, void *e)
{
	emitf(s, i, e);
}

/* 1 when i was emitted, 0 when it goes on to the common ops and omap[] */
static int
selins(Ins *i, void *v)
{
	E *e = v;
	char *l, *p, *rn;
	uint64_t s;
	int t;
	Con *c;

	/* book 29.12 store->load forwarding: the pending store state only
	 * survives to the immediately-following machine instruction, and only
	 * if that instruction is a load (a .loc directive does not affect
	 * registers or memory). Anything else in between could clobber the
	 * stored value's register, so it invalidates the state. */
	if (e->psz && i->op != Oload && i->op != Odbgloc)
		e->psz = 0;
	if (isqop(i->op)) {
		emitq(i, e);
		return 1;
	}
	if (i->op == Ocopy && KBASE(i->cls) == 1 && !req(i->to, i->arg[0])
	&& (isvslot(e->fn, i->to) || isvslot(e->fn, i->arg[0])
	    || (isreg(i->to) && isreg(i->arg[0])))) {
		/* whole v registers: SIMD values keep their upper lanes */
		qmove(i->to, i->arg[0], e);
		return 1;
	}
	if (i->op == Oswap && KBASE(i->cls) == 1) {
		fprintf(e->f, "\tmov\tv31.16b, v%d.16b\n"
			"\tmov\tv%d.16b, v%d.16b\n\tmov\tv%d.16b, v31.16b\n",
			vn(i->arg[0]), vn(i->arg[0]), vn(i->arg[1]), vn(i->arg[1]));
		return 1;
	}
	switch (i->op) {
	default:
		/* book 29.12: `ldr d, [b]` right after `str v, [b]` reloads the
		 * value just stored, so emit `mov d, v` and skip the load. The
		 * store is the immediately-preceding instruction, so v's register
		 * is untouched; d is the only register the load would write. */
		if (i->op == Oload && e->psz && optlevel >= 2 && !skip("stld")
		&& loadsz(i) == e->psz && e->psz == 8
		&& rtype(i->arg[0]) == RTmp
		&& req(i->arg[0], e->pbase)
		&& i->to.val != IP1) {
			Ref v = e->pval;
			e->psz = 0;
			if (!req(i->to, v)) {
				Ins fwd = (Ins){Ocopy, Kl, i->to, {v}, NULL, {NULL, NULL}};
				emitins(&fwd, e);
			}
			return 1;
		}
		/* an intervening load does not consume the pending store (it
		 * may clobber v's register), so invalidate it */
		if (i->op == Oload)
			e->psz = 0;
		/* record a register-indirect 64-bit store for the peephole */
		if (i->op == Ostorel && optlevel >= 2
		&& rtype(i->arg[0]) == RTmp
		&& rtype(i->arg[1]) == RTmp) {
			e->pval = i->arg[0];
			e->pbase = i->arg[1];
			e->psz = storesz(i);
		}
		if (isload(i->op))
			fixarg(&i->arg[0], loadsz(i), IP1, e);
		if (isstore(i->op) && rtype(i->arg[0]) == RCon) {
			assert(i->op >= Ostoreb && i->op <= Ostorel);
			i->arg[0] = TMP(ZR);
		}
		if (isstore(i->op)) {
			t = T.apple ? -1 : R18;
			if (fixarg(&i->arg[1], storesz(i), t, e)) {
				if (req(i->arg[0], TMP(IP1))) {
					fprintf(e->f,
						"\tfmov\t%c31, %c17\n",
						"ds"[i->cls == Kw],
						"xw"[i->cls == Kw]);
					i->arg[0] = TMP(V31);
					i->op = Ostores + (i->cls-Kw);
				}
				fixarg(&i->arg[1], storesz(i), IP1, e);
			}
		}
		return 0;
	case Onop:
	case Odbgloc:
	case Osyscall:
		return 0;
	case Oswitch: {
		/* the jump table dispatch (see selswitch): offsets from the
		 * table keep it position independent. Only x17 (IP1, never
		 * allocated) and the index (a private copy, dead after: see
		 * util.c) are written; x16 is an allocatable register and may
		 * hold a value live into the targets */
		Blk *b = emit_blk;
		uint id = id0 + b->id;
		char *x = rname(i->arg[0].val, Kl);

		fprintf(e->f,
			"\tcmp\t%s, #%u\n"
			"\tb.hs\t%s%d\n"
			"\tadr\tx17, %ssw%u\n"
			"\tldrsw\t%s, [x17, %s, lsl #2]\n"
			"\tadd\t%s, x17, %s\n"
			"\tbr\t%s\n",
			x, b->nsw,
			T.asloc, id0 + b->s1->id,
			T.asloc, id,
			x, x,
			x, x,
			x);
		swtable(b, id0, ".word", "", e->f);
		break;
	}
	case Ocopy:
		if (req(i->to, i->arg[0]))
			break;
		if (rtype(i->to) == RSlot) {
			/* slot or constant to slot: through x17, so a
			 * float moves as the integer of its width */
			if (!isreg(i->arg[0]) && KBASE(i->cls) == 1)
				i->cls = i->cls == Kd ? Kl : Kw;
			copyslot(i, TMP(IP1), &hooks, e, e->f);
			emitins(i, e);
			break;
		}
		assert(isreg(i->to));
		switch (rtype(i->arg[0])) {
		case RCon:
			c = &e->fn->con[i->arg[0].val];
			if (KBASE(i->cls) == 1) {
				fpcon(c, i->to.val, i->cls, e);
				break;
			}
			loadcon(c, i->to.val, i->cls, e);
			break;
		case RSlot:
			i->op = Oload;
			emitins(i, e);
			break;
		default:
			assert(i->to.val != IP1);
			return 0;
		}
		break;
	case Oaddr:
		assert(rtype(i->arg[0]) == RSlot);
		rn = rname(i->to.val, Kl);
		s = slot(i->arg[0], e);
		if (s <= 4095)
			fprintf(e->f, "\tadd\t%s, x29, #%"PRIu64"\n", rn, s);
		else if (s <= 65535)
			fprintf(e->f,
				"\tmov\t%s, #%"PRIu64"\n"
				"\tadd\t%s, x29, %s\n",
				rn, s, rn, rn
			);
		else
			fprintf(e->f,
				"\tmov\t%s, #%"PRIu64"\n"
				"\tmovk\t%s, #%"PRIu64", lsl #16\n"
				"\tadd\t%s, x29, %s\n",
				rn, s & 0xFFFF, rn, s >> 16, rn, rn
			);
		break;
	case Ocall:
		if (rtype(i->arg[0]) != RCon)
			return 0;
		c = callcon(e->fn, i->arg[0]);
		l = str(c->sym.id);
		p = l[0] == '"' ? "" : T.assym;
		if (emit_as) {
			char nm[512];
			void *q = a64_begin("bl");
			snprintf(nm, sizeof nm, "%s%s", p, l);
			a64_sym(q, emit_as->as, nm, 0);
			dcommit(q, "\tbl\t%s", nm);
		} else
			fprintf(e->f, "\tbl\t%s%s\n", p, l);
		break;
	case Osalloc:
		emitf("sub sp, sp, %0", i, e);
		if (!req(i->to, R))
			emitf("mov %=, sp", i, e);
		break;
	}
	return 1;
}

/* the callee-saved registers to their frame slots (ld: back from them):
 * two of a kind in adjacent slots go as one stp/ldp when the offset
 * encodes (a multiple of 8 up to 504), else one str/ldr each */
static void
savecs(E *e, int ld)
{
	Ins in;
	int *r, s, n, k, reg[64], sl[64];
	uint64_t o, base;

	s = (e->frame - e->padding) / 4;
	n = 0;
	for (r=arm64_rclob; *r>=0; r++)
		if (e->fn->reg & BIT(*r)) {
			s -= 2;
			reg[n] = *r;
			sl[n++] = s;
		}
	/* a big frame puts the save area past stp's reach (504): x17, which
	 * nothing allocates, points at its low end, and the pairs go from
	 * there (scan_token's 5 KB frame: 10 str/ldr a call, now 5 stp/ldp) */
	base = 0;
	if (n >= 2 && !skip("stpcs") && !skip("stpbig")) {
		uint64_t lo = slot(SLOT(sl[n-1]), e), hi = slot(SLOT(sl[0]), e);
		if (hi > 504 && hi - lo <= 504 && lo % 8 == 0 && lo < (1u << 24)) {
			if (lo >> 12)
				fprintf(e->f, "\tadd\tx17, x29, #%"PRIu64", lsl #12\n", lo >> 12);
			if (lo & 0xfff)
				fprintf(e->f, "\tadd\tx17, %s, #%"PRIu64"\n",
					lo >> 12 ? "x17" : "x29", lo & 0xfff);
			base = lo;
		}
	}
	for (k=0; k<n; k++) {
		if (k+1 < n && (reg[k] >= V0) == (reg[k+1] >= V0)
		&& !skip("stpcs")) {
			o = slot(SLOT(sl[k+1]), e);
			if (slot(SLOT(sl[k]), e) == o + 8 && o % 8 == 0
			&& o - base <= 504) {
				fprintf(e->f, "	%s	%s, ", ld ? "ldp" : "stp",
					rname(reg[k+1], reg[k] >= V0 ? Kd : Kl));
				fprintf(e->f, "%s, [%s, #%"PRIu64"]\n",
					rname(reg[k], reg[k] >= V0 ? Kd : Kl),
					base ? "x17" : "x29", o - base);
				k++;
				continue;
			}
		}
		if (base) {
			o = slot(SLOT(sl[k]), e);
			fprintf(e->f, "\t%s\t%s, [x17, #%"PRIu64"]\n",
				ld ? "ldr" : "str",
				rname(reg[k], reg[k] >= V0 ? Kd : Kl), o - base);
			continue;
		}
		memset(&in, 0, sizeof in);
		if (ld) {
			in.op = Oload;
			in.cls = reg[k] >= V0 ? Kd : Kl;
			in.to = TMP(reg[k]);
			in.arg[0] = SLOT(sl[k]);
		} else {
			in.op = reg[k] >= V0 ? Ostored : Ostorel;
			in.arg[0] = TMP(reg[k]);
			in.arg[1] = SLOT(sl[k]);
		}
		emitins(&in, e);
	}
}

/* the epilogue before a ret (or a tail call's branch): callee-saved
 * registers back, the frame down */
static void
epilog(E *e)
{
	uint64_t o;

	if (e->frameless || e->bare)
		return;
	if (gflag && e->fn->dbg)
		emitdbgloc(e->fn->dbg->lastline, DBG_COL1(e->fn->dbg, lastfile), e->f);
	if (gflag)
		fputs("\t.cfi_remember_state\n", e->f);
	savecs(e, 1);
	if (e->fn->dynalloc)
		fputs("\tmov sp, x29\n", e->f);
	o = e->frame + 16;
	if (e->fn->vararg && !T.apple)
		o += 192;
	if (o <= 504) {
		fprintf(e->f,
			"\tldp\tx29, x30, [sp], %"PRIu64"\n",
			o
		);
		if (gflag) {
			fputs("\t.cfi_restore x29\n", e->f);
			fputs("\t.cfi_restore x30\n", e->f);
			fputs("\t.cfi_def_cfa sp, 0\n", e->f);
		}
	} else if (o - 16 <= 4095) {
		fputs("\tldp\tx29, x30, [sp], 16\n", e->f);
		if (gflag) {
			fputs("\t.cfi_restore x29\n", e->f);
			fputs("\t.cfi_restore x30\n", e->f);
			fprintf(e->f, "\t.cfi_def_cfa sp, %"PRIu64"\n", o - 16);
		}
		fprintf(e->f,
			"\tadd\tsp, sp, #%"PRIu64"\n",
			o - 16
		);
		if (gflag)
			fputs("\t.cfi_def_cfa sp, 0\n", e->f);
	} else if (o - 16 <= 65535) {
		fputs("\tldp\tx29, x30, [sp], 16\n", e->f);
		if (gflag) {
			fputs("\t.cfi_restore x29\n", e->f);
			fputs("\t.cfi_restore x30\n", e->f);
			fprintf(e->f, "\t.cfi_def_cfa sp, %"PRIu64"\n", o - 16);
		}
		fprintf(e->f,
			"\tmov\tx16, #%"PRIu64"\n"
			"\tadd\tsp, sp, x16\n",
			o - 16
		);
		if (gflag)
			fputs("\t.cfi_def_cfa sp, 0\n", e->f);
	} else {
		fputs("\tldp\tx29, x30, [sp], 16\n", e->f);
		if (gflag) {
			fputs("\t.cfi_restore x29\n", e->f);
			fputs("\t.cfi_restore x30\n", e->f);
			fprintf(e->f, "\t.cfi_def_cfa sp, %"PRIu64"\n", o - 16);
		}
		fprintf(e->f,
			"\tmov\tx16, #%"PRIu64"\n"
			"\tmovk\tx16, #%"PRIu64", lsl #16\n"
			"\tadd\tsp, sp, x16\n",
			(o - 16) & 0xFFFF, (o - 16) >> 16
		);
		if (gflag)
			fputs("\t.cfi_def_cfa sp, 0\n", e->f);
	}
}

/* a tail call: the block ends in a direct call whose result is returned
 * as it is, and nothing can point into this frame (no address of a slot
 * or of stack-passed arguments was taken: no Oaddr, no Osalloc), so the
 * frame can go before the call: the epilogue, then b instead of bl+ret */
static Ins *
tailcall(Blk *b, E *e)
{
	Blk *bb;
	Ins *i, *last;

	/* simpljmp sends every return through one empty ret0 block */
	if (gflag || e->fn->vararg || e->fn->dynalloc || optlevel < 2 || skip("ret0"))
		return 0;
	if (b->jmp.type != Jret0 && !(b->jmp.type == Jjmp && b->s1
	&& b->s1->nins == 0 && b->s1->jmp.type == Jret0))
		return 0;
	last = 0;
	for (i=&b->ins[b->nins]; i>b->ins;)
		if ((--i)->op != Onop && i->op != Odbgloc) {
			last = i;
			break;
		}
	if (!last || last->op != Ocall || rtype(last->arg[0]) != RCon)
		return 0;
	for (bb=e->fn->start; bb; bb=bb->link)
		for (i=bb->ins; i<&bb->ins[bb->nins]; i++)
			if (i->op == Oaddr || i->op == Osalloc)
				return 0;
	return last;
}

/* shrink.c: does b leave by a tail call, its only call? */
static int
baretail(Blk *b, void *e)
{
	Ins *i, *tc;

	if (!(tc = tailcall(b, e)))
		return 0;
	for (i=b->ins; i<&b->ins[b->nins]; i++)
		if (i->op == Ocall && i != tc)
			return 0;
	return 1;
}

/* no frame record needed: nothing on the stack (no slots, no callee-saved
 * registers to keep), and every call a tail call, so x30 still holds the
 * caller's return address and sp its stack pointer at every ret / b */
static int
frameless(E *e)
{
	Blk *b;
	Ins *i, *call;
	int *r, n, k;

	if (gflag || optlevel < 2 || e->fn->vararg || e->fn->dynalloc || skip("leaf")
	|| e->frame != 0)
		return 0;
	for (r=arm64_rclob; *r>=0; r++)
		if (e->fn->reg & BIT(*r))
			return 0;
	for (b=e->fn->start; b; b=b->link) {
		n = 0;
		call = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Oaddr || i->op == Osalloc)
				return 0;
			/* incoming stack arguments are read through x29 */
			if (rtype(i->to) == RSlot || rtype(i->arg[0]) == RSlot
			|| rtype(i->arg[1]) == RSlot)
				return 0;
			for (k=0; k<2; k++)
				if (rtype(i->arg[k]) == RMem
				&& rtype(e->fn->mem[i->arg[k].val].base) == RSlot)
					return 0;
			if (i->op == Ocall) {
				n++;
				call = i;
			}
		}
		if (n && (n > 1 || tailcall(b, e) != call))
			return 0;
	}
	return 1;
}

static void
framelayout(E *e)
{
	int *r;
	uint o;
	uint64_t f;

	for (o=0, r=arm64_rclob; *r>=0; r++)
		o += 1 & (e->fn->reg >> *r);
	f = e->fn->slot;
	f = (f + 3) & -4;
	o += o & 1;
	e->padding = 4*(f-e->fn->slot);
	e->frame = 4*f + 8*o;
	/* C082 — frame size exceeds the AArch64 limit (book 29.14) */
	if (e->frame > 0x7fffffffull)
		codeerr(CFrameTooBig,
			"frame size %"PRIu64" exceeds the AArch64 limit (2 GiB)", e->frame);
}

/*

  Stack-frame layout:

  +=============+
  | varargs     |
  |  save area  |
  +-------------+
  | callee-save |  ^
  |  registers  |  |
  +-------------+  |
  |    ...      |  |
  | spill slots |  |
  |    ...      |  | e->frame
  +-------------+  |
  |    ...      |  |
  |   locals    |  |
  |    ...      |  |
  +-------------+  |
  | e->padding  |  v
  +-------------+
  |  saved x29  |
  |  saved x30  |
  +=============+ <- x29

*/

/* no-libc program entry (book 29.5.4, 30.2): Linux AArch64 _start.
 * At entry sp points to argc; sp+8 is argv. Calls the given entry
 * symbol (main by convention) with argc/argv, then exits with main's
 * return value via SYS_exit (93). */
void
arm64_emitstart(FILE *f, const char *sym)
{
	fputs(".text\n", f);
	fputs(".balign 16\n", f);
	fputs(".globl _start\n", f);
	fputs("_start:\n", f);
	/* thread-local storage: the runtime's __sigma_tls_init maps the main
	 * thread's block (layout 2); 0 when the program has none */
	if (start_tls) {
		fputs("\tmov x0, sp\n", f);
		fputs("\tmov x1, #2\n", f);
		fprintf(f, "\tbl %s__sigma_tls_init\n", T.assym);
		fputs("\tcbz x0, 1f\n", f);
		fputs("\tmsr tpidr_el0, x0\n", f);
		fputs("1:\n", f);
	}
	fprintf(f, "\tldr x0, [sp]\n");		/* argc */
	fprintf(f, "\tadd x1, sp, 8\n");		/* argv */
	fprintf(f, "\tbl %s%s\n", T.assym, sym);
	fprintf(f, "\tmov x8, #93\n");		/* SYS_exit */
	fputs("\tsvc #0\n", f);
	fputs(".type _start, @function\n", f);
	fputs(".size _start, .-_start\n", f);
}

/* -g (book 26.2): after `stp x29, x30, [sp, -N]!` (any of the four
 * prologue forms), the CFA is sp + N with N = frame + 16 (+192 for the
 * vararg save area pushed first); x29 sits at the bottom of the frame
 * (offset -N) and x30 at offset -(N-8). There is no pushed return
 * address on AArch64 (x30 lives in the frame), so the cfa offset is
 * exactly the number of bytes the stp subtracted. The caller emits
 * .cfi_def_cfa_register x29 after `mov x29, sp`. */
static void
arm64_cfi_frame(FILE *f, uint64_t frame, int vararg)
{
	uint64_t v = vararg ? 192 : 0;

	fprintf(f, "\t.cfi_def_cfa_offset %"PRIu64"\n", frame + 16 + v);
	fprintf(f, "\t.cfi_offset x29, -%"PRIu64"\n", frame + 16 + v);
	fprintf(f, "\t.cfi_offset x30, -%"PRIu64"\n", frame + 8 + v);
}

/* the frame: record, slots, callee-saved registers */
static void
prolog(E *e)
{
	int n;


	if (e->fn->vararg && !T.apple) {
		if (e->fn->vanofp)
			fprintf(e->f, "\tsub\tsp, sp, #128\n");
		else
			for (n=7; n>=0; n--)
				fprintf(e->f, "\tstr\tq%d, [sp, -16]!\n", n);
		for (n=7; n>=0; n-=2)
			fprintf(e->f, "\tstp\tx%d, x%d, [sp, -16]!\n", n-1, n);
		if (gflag)
			fputs("\t.cfi_def_cfa_offset 192\n", e->f);
	}

	if (e->frame + 16 <= 512) {
		fprintf(e->f,
			"\tstp\tx29, x30, [sp, -%"PRIu64"]!\n",
			e->frame + 16
		);
		if (gflag)
			arm64_cfi_frame(e->f, e->frame, e->fn->vararg);
	} else if (e->frame <= 4095) {
		fprintf(e->f,
			"\tsub\tsp, sp, #%"PRIu64"\n",
			e->frame
		);
		if (gflag)
			fprintf(e->f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
				e->frame + (e->fn->vararg ? 192 : 0));
		fprintf(e->f,
			"\tstp\tx29, x30, [sp, -16]!\n"
		);
		if (gflag)
			arm64_cfi_frame(e->f, e->frame, e->fn->vararg);
	} else if (e->frame <= 65535) {
		fprintf(e->f,
			"\tmov\tx16, #%"PRIu64"\n"
			"\tsub\tsp, sp, x16\n",
			e->frame
		);
		if (gflag)
			fprintf(e->f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
				e->frame + (e->fn->vararg ? 192 : 0));
		fputs("\tstp\tx29, x30, [sp, -16]!\n", e->f);
		if (gflag)
			arm64_cfi_frame(e->f, e->frame, e->fn->vararg);
	} else {
		fprintf(e->f,
			"\tmov\tx16, #%"PRIu64"\n"
			"\tmovk\tx16, #%"PRIu64", lsl #16\n"
			"\tsub\tsp, sp, x16\n",
			e->frame & 0xFFFF, e->frame >> 16
		);
		if (gflag)
			fprintf(e->f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
				e->frame + (e->fn->vararg ? 192 : 0));
		fputs("\tstp\tx29, x30, [sp, -16]!\n", e->f);
		if (gflag)
			arm64_cfi_frame(e->f, e->frame, e->fn->vararg);
	}
	fputs("\tmov\tx29, sp\n", e->f);
	if (gflag)
		fputs("\t.cfi_def_cfa_register x29\n", e->f);
	savecs(e, 0);
}

void
arm64_emitfn(Fn *fn, FILE *out)
{
	static char *ctoa[][2] = {
	#define X(c, s, n) [c] = {s, n},
		CMP(X)
	#undef X
	};
	int n, c, lbl, branchnz, carryadd;
	char rd[8], ra[8], rb[8];
	Blk *b, *t;
	Ins *i, *cbzcmp, *last, *skipcmp, *carryflag, *tc, *mul, *madd, *j;
	E *e;

	e = &(E){.f = out, .fn = fn};
	if (T.apple)
		e->fn->lnk.align = 4;
	emitfnlnk(e->fn->name, &e->fn->lnk, e->f);
	if (gflag && e->fn->dbg)
		emitdbgloc(e->fn->dbg->line, DBG_COL1(e->fn->dbg, file), e->f);
	/* -g (book 26.2): .cfi directives -> .eh_frame so a panic's
	 * glibc backtrace() can unwind. CFA + x29/x30 (fp/lr) suffice:
	 * the return address lives in x30, restored from the frame. */
	if (gflag)
		fputs("\t.cfi_startproc\n", e->f);
	/* no "bti c" (hint #34) landing pad: sigil emits no
	 * .note.gnu.property BTI marking, so no image of ours runs with BTI
	 * enforced and the pad was one wasted instruction per call */
	framelayout(e);
	e->frameless = frameless(e);
	e->save = e->frameless ? NULL : shrinkwrap(e->fn, arm64_rclob, baretail, e);
	e->bare = 0;
	if (!e->frameless && !e->save)
		prolog(e);
	for (lbl=0, b=e->fn->start; b; b=b->link) {
		/* book 29.12: never forward a store across a block edge (a
		 * different path could reach the load without the store) */
		e->psz = 0;
		/* -g: label every block so DW_OP_regN loclist ranges (D3)
		 * have stable anchors (.L<id0+id>). */
		if (gflag || lbl || b->npred > 1)
			fprintf(e->f, "%s%d:\n", T.asloc, id0+b->id);
		emit_blk = b;
		if (e->save) {
			e->bare = !dom(e->save, b);
			if (b == e->save)
				prolog(e);
		}
		cbzcmp = 0;
		if (b->jmp.type >= Jjf && b->jmp.type <= Jjf1) {
			c = b->jmp.type - Jjf;
			if (c == Cieq || c == Cine) {
				last = 0;
				for (i=&b->ins[b->nins]; i>b->ins;)
					if ((--i)->op != Onop && i->op != Odbgloc) {
						last = i;
						break;
					}
				if (last && last->op == Oacmp
				&& KBASE(last->cls) == 0 && isreg(last->arg[0])
				&& rtype(last->arg[1]) == RCon
				&& e->fn->con[last->arg[1].val].type == CBits
				&& e->fn->con[last->arg[1].val].bits.i == 0)
					cbzcmp = last;
			}
		}
		skipcmp = carryflag = 0;
		carryadd = 0;
		tc = tailcall(b, e);
		mul = madd = 0;
		for (i=b->ins; i!=&b->ins[b->nins]; i++) {
			if (i == cbzcmp || i == skipcmp)
				continue;
			if (i == tc) {
				Con *cc = &e->fn->con[i->arg[0].val];
				char nm[512];

				epilog(e);
				snprintf(nm, sizeof nm, "%s%s",
					str(cc->sym.id)[0] == '"' ? "" : T.assym,
					str(cc->sym.id));
				if (emit_as) {
					void *q = a64_begin("b");
					a64_sym(q, emit_as->as, nm, 0);
					dcommit(q, "\tb\t%s", nm);
				} else
					fprintf(e->f, "\tb\t%s\n", nm);
				continue;
			}
			if (i == carryflag) {
				/* adds sets C on carry; subs clears C on borrow. */
				fprintf(e->f, "\tcset\t%s, %s\n",
					rname(i->to.val, Kw), carryadd ? "cs" : "cc");
				skipcmp = carryflag = 0;
				continue;
			}
			if (i == madd) {
				maddemit(mul, i, e);
				madd = 0;
				continue;
			}
			if (!madd && (j = maddfind(i, &b->ins[b->nins], e))) {
				mul = i;
				madd = j;
				continue;
			}
			if (widecarry(i, &b->ins[b->nins], &skipcmp, &carryflag)) {
				strcpy(rd, rname(i->to.val, i->cls));
				strcpy(ra, rname(i->arg[0].val, i->cls));
				strcpy(rb, rname(i->arg[1].val, i->cls));
				fprintf(e->f, "\t%s\t%s, %s, %s\n",
					i->op == Oadd ? "adds" : "subs",
					rd, ra, rb);
				e->psz = 0;
				carryadd = i->op == Oadd;
				continue;
			}
			if (qpair(i, &b->ins[b->nins], e)) {
				i += 1;
				continue;
			}
			if (i->op == Oswap && (n = swaprot(i, &b->ins[b->nins], e))) {
				i += n - 1;
				continue;
			}
			if (i->op == Oqsela && selfuse(i, &b->ins[b->nins], e)) {
				i += 2;
				continue;
			}
			if (logshift(i, &b->ins[b->nins], b, e)) {
				i += 1;
				continue;
			}
			emitins(i, e);
		}
		lbl = 1;
		switch (b->jmp.type) {
		case Jswitch:
			/* the dispatch is the Oswitch instruction */
			break;
		case Jhlt:
			fprintf(e->f, "\tbrk\t#1000\n");
			break;
		case Jret0:
			if (tc)
				break; /* the tail call left already */
			epilog(e);
			fprintf(e->f, "\tret\n");
			/* blocks after the epilogue (e.g. a chk panic block) still
			 * have the frame up: revert the unwind state. */
			if (gflag)
				fputs("\t.cfi_restore_state\n", e->f);
			break;
		case Jjmp:
			if (tc)
				break; /* the tail call left already */
		Jmp:
			if (b->s1 != b->link) {
				if (emit_as) {
					char nm[64];
					void *q = a64_begin("b");
					snprintf(nm, sizeof nm, "%s%d", T.asloc, id0+b->s1->id);
					a64_sym(q, emit_as->as, nm, 0);
					dcommit(q, "\tb\t%s", nm);
				} else
					fprintf(e->f,
						"\tb\t%s%d\n",
						T.asloc, id0+b->s1->id
					);
			} else
				lbl = 0;
			break;
		default:
			c = b->jmp.type - Jjf;
			if (c < 0 || c > NCmp)
				die("unhandled jump %d", b->jmp.type);
			/* neither is next: the conditional branch is the one that
			 * goes back, so that a loop runs one branch a turn */
			if (b->link == b->s2 || (b->link != b->s1
			&& b->s1->id <= b->id && b->s2->id > b->id)) {
				t = b->s1;
				b->s1 = b->s2;
				b->s2 = t;
				n = 0;
			} else
				n = 1;
			if (cbzcmp) {
				branchnz = n ? c == Cieq : c == Cine;
				if (emit_as) {
					char nm[64];
					void *q = a64_begin(branchnz ? "cbnz" : "cbz");
					snprintf(nm, sizeof nm, "%s%d", T.asloc, id0+b->s2->id);
					dreg(q, cbzcmp->arg[0].val, cbzcmp->cls);
					a64_sym(q, emit_as->as, nm, 0);
					dcommit(q, "\tcb%s\t%s, %s",
						branchnz ? "nz" : "z",
						rname(cbzcmp->arg[0].val, cbzcmp->cls), nm);
				} else
					fprintf(e->f, "\tcb%s\t%s, %s%d\n",
						branchnz ? "nz" : "z",
						rname(cbzcmp->arg[0].val, cbzcmp->cls),
						T.asloc, id0+b->s2->id);
			} else if (emit_as) {
				char nm[64], mn[16];
				void *q;
				snprintf(mn, sizeof mn, "b%s", ctoa[c][n]);
				q = a64_begin(mn);
				snprintf(nm, sizeof nm, "%s%d", T.asloc, id0+b->s2->id);
				a64_sym(q, emit_as->as, nm, 0);
				dcommit(q, "\t%s\t%s", mn, nm);
			} else
				fprintf(e->f,
					"\tb%s\t%s%d\n",
					ctoa[c][n], T.asloc, id0+b->s2->id
				);
			goto Jmp;
		}
	}
	if (gflag && fn->dbg)
		fn->dbg->lblbase = id0; /* base of this fn's .L labels */
	id0 += e->fn->nblk;
	T.emitdwarf(fn, out);
	if (!T.apple)
		elf_emitfnfin(fn->name, out);
}

/* internal reg -> DWARF reg number (DWARF AArch64: x0..x30, sp, v0..) */
static int
arm64_regdw(int r)
{
	if (r >= R0 && r <= R28)
		return r - R0;         /* x0..x28 */
	if (r == FP)
		return 29;             /* x29 */
	if (r == LR)
		return 30;             /* x30 */
	if (r == SP)
		return 31;
	if (r >= V0 && r <= V30)
		return 64 + (r - V0);  /* v0..v30 */
	return -1;
}

void
arm64_emitdwarf(Fn *fn, FILE *f)
{
	DwarfFn *dbg = fn->dbg;
	uint64_t fr, padding;
	int i;

	if (!gflag || !dbg)
		return;
	dbg->regdw = arm64_regdw;
	dbg->lblpfx = ".L";
	dbg->fbreg = 29; /* x29 */
	fr = (fn->slot + 3) & -4;
	padding = 4 * (fr - fn->slot);
	for (i = 0; i < dbg->nvars; i++) {
		DwarfVar *v = &dbg->vars[i];
		if (v->slot < 0)
			continue;
		v->off = 16 + padding + 4 * (int64_t)v->slot;
	}
	dwarf_subprogram(dbg, fn, f);
}
