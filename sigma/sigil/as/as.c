/*
 * sigil's built-in assembler: target-neutral core. See as.h.
 */
#include <ctype.h>
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "as.h"

#define MAXPASS 64

enum { GAS_FRAGHDR = 120, GAS_CHUNK = 4064, GAS_CHUNKHDR = 16 };

/* ── small utilities ─────────────────────────────────────────────────── */

static void *
xmalloc(size_t n)
{
	void *p = malloc(n ? n : 1);
	if (!p) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	return p;
}

static void *
xrealloc(void *p, size_t n)
{
	p = realloc(p, n ? n : 1);
	if (!p) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	return p;
}

char *
as_dupn(const char *s, size_t n)
{
	char *d = xmalloc(n + 1);
	memcpy(d, s, n);
	d[n] = 0;
	return d;
}

const char *
as_skipws(const char *p)
{
	while (*p == ' ' || *p == '\t')
		p++;
	return p;
}

int
as_ident_start(int c)
{
	return isalpha(c) || c == '_' || c == '.' || c == '$';
}

int
as_ident_char(int c)
{
	return isalnum(c) || c == '_' || c == '.' || c == '$';
}

static void
buf_reserve(AsBuf *b, size_t add)
{
	if (b->n + add <= b->cap)
		return;
	size_t c = b->cap ? b->cap * 2 : 256;
	while (c < b->n + add)
		c *= 2;
	b->p = xrealloc(b->p, c);
	b->cap = c;
}

void
as_bytes(AsBuf *b, const void *p, size_t n)
{
	buf_reserve(b, n);
	memcpy(b->p + b->n, p, n);
	b->n += n;
}

void as_b8(AsBuf *b, uint8_t x) { as_bytes(b, &x, 1); }

void
as_b16(AsBuf *b, uint16_t x)
{
	uint8_t t[2] = {x, x >> 8};
	as_bytes(b, t, 2);
}

void
as_b32(AsBuf *b, uint32_t x)
{
	uint8_t t[4];
	as_wr32(t, x);
	as_bytes(b, t, 4);
}

uint32_t
as_rd32(const uint8_t *p)
{
	return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

void
as_wr32(uint8_t *p, uint32_t x)
{
	p[0] = x; p[1] = x >> 8; p[2] = x >> 16; p[3] = x >> 24;
}

static void
buf_zero(AsBuf *b, size_t n)
{
	buf_reserve(b, n);
	memset(b->p + b->n, 0, n);
	b->n += n;
}

int
as_err(As *a, const char *fmt, ...)
{
	va_list ap;

	if (a->quiet) {
		a->quieterr++;
		return -1;
	}
	fprintf(stderr, "%s:%d: sigil-as: ", a->file,
		a->curst ? a->curst->line : 0);
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	if (a->curst)
		fprintf(stderr, " [%s %s]", a->curst->op, a->curst->args);
	fputc('\n', stderr);
	a->errors++;
	return -1;
}

/* ── symbols ─────────────────────────────────────────────────────────── */

static size_t
hash(const char *s, size_t n)
{
	size_t h = 2166136261u;
	while (n--)
		h = (h ^ (unsigned char)*s++) * 16777619u;
	return h;
}

AsSym *
as_symn(As *a, const char *name, size_t n)
{
	size_t h, i;
	AsSym *s;

	if (a->nsym * 2 >= a->hcap) {
		size_t nc = a->hcap ? a->hcap * 2 : 4096;
		AsSym **nt = calloc(nc, sizeof *nt);
		if (!nt) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
		for (i = 0; i < a->hcap; i++)
			while ((s = a->htab[i])) {
				a->htab[i] = s->hnext;
				h = hash(s->name, strlen(s->name)) & (nc - 1);
				s->hnext = nt[h];
				nt[h] = s;
			}
		free(a->htab);
		a->htab = nt;
		a->hcap = nc;
	}
	h = hash(name, n) & (a->hcap - 1);
	for (s = a->htab[h]; s; s = s->hnext)
		if (strncmp(s->name, name, n) == 0 && s->name[n] == 0) {
			int ph = a->final ? 2 : a->pass > 0;
			if (ph < s->phase) {
				s->phase = (uint8_t)ph;
				s->seq = a->symseq++;
			}
			return s;
		}
	s = calloc(1, sizeof *s);
	if (!s) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	s->name = as_dupn(name, n);
	s->sec = AS_SEC_UNDEF;
	s->bind = OBJELF_STB_LOCAL;
	s->elfid = OBJELF_INVALID;
	s->lastpass = -1;
	s->phase = (uint8_t)(a->final ? 2 : a->pass > 0);
	s->seq = a->symseq++;
	s->hnext = a->htab[h];
	a->htab[h] = s;
	if (a->nsym == a->csyms) {
		a->csyms = a->csyms ? a->csyms * 2 : 1024;
		a->syms = xrealloc(a->syms, a->csyms * sizeof *a->syms);
	}
	a->syms[a->nsym++] = s;
	return s;
}

AsSym *
as_sym(As *a, const char *name)
{
	return as_symn(a, name, strlen(name));
}

int
as_label_addr(As *a, AsSym *s, int64_t *addr)
{
	AsSec *sec = &a->secs[a->cursec];

	*addr = (int64_t)s->off;
	if (s->lastpass == a->pass || s->flushed || a->final || a->stretch == 0)
		return 1;
	if (a->stretch < 0 || s->region == sec->region) {
		*addr += a->stretch;
		return 1;
	}
	/* forward across an alignment: keep the old address, unless the
	 * growth so far has carried us past it */
	return *addr >= (int64_t)as_pc(a);
}

int
as_sym_local(AsSym *s)
{
	return s->bind == OBJELF_STB_LOCAL;
}

static int
is_temp(const char *name)
{
	return name[0] == '.' && name[1] == 'L';
}

/* ── expressions ─────────────────────────────────────────────────────── */

uint64_t
as_pc(As *a)
{
	return a->secs[a->cursec].size;
}

/*
 * GAS's fragments, as binutils 2.44 on a 64-bit host makes them. Where a
 * fragment starts matters to RISC-V branch relaxation: GAS's first size
 * estimate puts a label it has not reached at its offset in its fragment
 * (that fragment's address is still 0), so a branch whose distance is on
 * the edge can come out long. A fragment ends after every relaxable item
 * (frag_var) and HI20-class instruction, and also wherever the section's
 * obstack runs out of room: frag_grow then starts a new fragment, with
 * its 120-byte header (SIZEOF_STRUCT_FRAG), in a new chunk. Chunks are
 * libiberty's default 4064 bytes, contents 16 bytes in; the frag obstack
 * aligns objects to 8 (alignof (fragS)).
 */
static void
gas_frag_new(AsSec *s, uint64_t chunk, uint64_t at)
{
	s->obused = (s->obused + 7) & ~7u;          /* obstack_finish */
	if (s->obused > s->obcap)
		s->obused = s->obcap;
	if (s->obcap - s->obused < GAS_FRAGHDR) {   /* _obstack_newchunk */
		uint64_t size = GAS_FRAGHDR + 100;
		if (size < chunk)
			size = chunk;
		s->obcap = (uint32_t)(size - GAS_CHUNKHDR);
		s->obused = 0;
	}
	s->obused += GAS_FRAGHDR;
	s->fragaddr = at;
}

/* frag_grow: room for n more bytes, in a new fragment if need be */
static void
gas_frag_grow(AsSec *s, size_t n, uint64_t at)
{
	uint64_t chunk = GAS_CHUNK, want;

	if (s->obcap - s->obused >= n)
		return;
	want = (n < 0x10000 ? 2 * (uint64_t)n : n + 0x10000) + GAS_FRAGHDR;
	if (want > chunk)
		chunk = want;
	while (s->obcap - s->obused < n)
		gas_frag_new(s, chunk, at);
}

void
as_gas_more(As *a, size_t n, uint64_t at)
{
	AsSec *s = &a->secs[a->cursec];

	gas_frag_grow(s, n, at);
	s->obused += (uint32_t)n;
	a->gasdone = 1;
}

void
as_gas_var(As *a, size_t max, uint64_t at, uint64_t end)
{
	AsSec *s = &a->secs[a->cursec];

	gas_frag_grow(s, max, at);
	s->obused += (uint32_t)max;
	gas_frag_new(s, GAS_CHUNK, end);
	a->gasdone = 1;
}

void
as_gas_new(As *a, uint64_t at)
{
	gas_frag_new(&a->secs[a->cursec], GAS_CHUNK, at);
	a->gasdone = 1;
}

static AsSym *
dot_sym(As *a)
{
	/* a fresh anonymous symbol at the current location */
	AsSym *s = calloc(1, sizeof *s);
	if (!s) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	s->name = ".";
	s->defined = 1;
	s->sec = a->cursec;
	s->off = as_pc(a);
	s->elfid = OBJELF_INVALID;
	return s;
}

/* a value read while a symbol in it is undefined: as_flush may not lay
 * out a chunk that does (the symbol may be placed later in the file) */
long as_undefreads;

static int
val_isconst(AsVal *v)
{
	if (v->add && v->sub && (!v->add->defined || !v->sub->defined))
		as_undefreads++;
	if (v->add && v->sub && v->add->defined && v->sub->defined
	&& v->add->sec == v->sub->sec && v->add->sec >= 0) {
		v->off += (int64_t)(v->add->off - v->sub->off);
		v->add = v->sub = 0;
	}
	return !v->add && !v->sub;
}

int
as_const(As *a, AsVal *v, int64_t *out)
{
	(void)a;
	if (!val_isconst(v))
		return 0;
	*out = v->off;
	return 1;
}

static const char *expr_bin(As *, const char *, AsVal *, int);

static const char *
parse_number(As *a, const char *p, int64_t *out)
{
	char *end;
	uint64_t x;

	if (p[0] == '\'') {
		if (p[1] == '\\') {
			switch (p[2]) {
			case 'n': x = '\n'; break;
			case 't': x = '\t'; break;
			case '0': x = 0; break;
			default: x = (unsigned char)p[2];
			}
			p += 3;
		} else {
			x = (unsigned char)p[1];
			p += 2;
		}
		if (*p == '\'')
			p++;
		*out = (int64_t)x;
		return p;
	}
	errno = 0;
	if (p[0] == '0' && (p[1] == 'b' || p[1] == 'B'))
		x = strtoull(p + 2, &end, 2);
	else
		x = strtoull(p, &end, 0);
	if (errno || end == p) {
		as_err(a, "bad number");
		return 0;
	}
	*out = (int64_t)x;
	return end;
}

static const char *
expr_unary(As *a, const char *p, AsVal *v)
{
	p = as_skipws(p);
	memset(v, 0, sizeof *v);
	if (*p == '-' || *p == '~' || *p == '+') {
		int op = *p;
		p = expr_unary(a, p + 1, v);
		if (!p)
			return 0;
		if (op == '+')
			return p;
		if (!val_isconst(v)) {
			if (op == '-' && !v->sub) {
				/* -sym: only meaningful inside a difference */
				v->sub = v->add;
				v->add = 0;
				v->off = -v->off;
				return p;
			}
			as_err(a, "cannot negate a symbol");
			return 0;
		}
		v->off = op == '-' ? -v->off : ~v->off;
		return p;
	}
	if (*p == '(') {
		p = expr_bin(a, p + 1, v, 0);
		if (!p)
			return 0;
		p = as_skipws(p);
		if (*p != ')') {
			as_err(a, "missing ')'");
			return 0;
		}
		return p + 1;
	}
	if (isdigit((unsigned char)*p) || *p == '\'') {
		return parse_number(a, p, &v->off);
	}
	if (*p == '"') {
		const char *q = strchr(p + 1, '"');
		if (!q) {
			as_err(a, "unterminated quoted symbol");
			return 0;
		}
		v->add = as_symn(a, p + 1, q - p - 1);
		return q + 1;
	}
	if (*p == '.' && !as_ident_char((unsigned char)p[1])) {
		v->add = dot_sym(a);
		return p + 1;
	}
	if (as_ident_start((unsigned char)*p)) {
		const char *q = p;
		while (as_ident_char((unsigned char)*q))
			q++;
		v->add = as_symn(a, p, q - p);
		return q;
	}
	as_err(a, "bad expression");
	return 0;
}

static int
prec(const char *p, int *len)
{
	*len = 1;
	switch (*p) {
	case '|': return 1;
	case '^': return 2;
	case '&': return 3;
	case '<': if (p[1] == '<') { *len = 2; return 4; } return 0;
	case '>': if (p[1] == '>') { *len = 2; return 4; } return 0;
	case '+': case '-': return 5;
	case '*': case '/': case '%': return 6;
	}
	return 0;
}

static const char *
expr_bin(As *a, const char *p, AsVal *v, int minp)
{
	p = expr_unary(a, p, v);
	while (p) {
		int len, pr;
		AsVal r;
		char op;

		p = as_skipws(p);
		pr = prec(p, &len);
		if (!pr || pr <= minp)
			return p;
		op = *p;
		p = expr_bin(a, p + len, &r, pr);
		if (!p)
			return 0;
		if (op == '+' || op == '-') {
			if (op == '-') {
				AsSym *t = r.add;
				r.add = r.sub;
				r.sub = t;
				r.off = -r.off;
			}
			v->off += r.off;
			if (r.add) {
				if (v->add) {
					as_err(a, "expression adds two symbols");
					return 0;
				}
				v->add = r.add;
			}
			if (r.sub) {
				if (v->sub) {
					as_err(a, "expression subtracts two symbols");
					return 0;
				}
				v->sub = r.sub;
			}
			continue;
		}
		if (!val_isconst(v) || !val_isconst(&r)) {
			as_err(a, "non-constant operand to '%c'", op);
			return 0;
		}
		switch (op) {
		case '|': v->off |= r.off; break;
		case '^': v->off ^= r.off; break;
		case '&': v->off &= r.off; break;
		case '<': v->off = (int64_t)((uint64_t)v->off << r.off); break;
		case '>': v->off >>= r.off; break;
		case '*': v->off *= r.off; break;
		case '/':
		case '%':
			if (!r.off) {
				as_err(a, "division by zero");
				return 0;
			}
			v->off = op == '/' ? v->off / r.off : v->off % r.off;
			break;
		}
	}
	return p;
}

const char *
as_expr(As *a, const char *p, AsVal *v)
{
	return expr_bin(a, p, v, 0);
}

int
as_expr_all(As *a, const char *p, AsVal *v)
{
	p = as_expr(a, p, v);
	if (!p)
		return -1;
	p = as_skipws(p);
	if (*p)
		return as_err(a, "junk after expression: '%s'", p);
	return 0;
}

int
as_pcrel_local(As *a, AsVal *v, int sec, uint64_t pc, int64_t *delta)
{
	(void)a;
	if (v->sub || !v->add || !v->add->defined || v->add->sec != sec)
		return 0;
	*delta = (int64_t)(v->add->off - pc) + v->off;
	return 1;
}

int
as_split(char *s, char **out, int max)
{
	int n = 0, depth = 0, q = 0;
	char *start = s;

	s = (char *)as_skipws(s);
	start = s;
	if (!*s)
		return 0;
	for (;; s++) {
		if (q) {
			if (*s == '\\' && s[1])
				s++;
			else if (*s == '"')
				q = 0;
			else if (!*s)
				break;
			continue;
		}
		if (*s == '"')
			q = 1;
		else if (*s == '[' || *s == '(' || *s == '{')
			depth++;
		else if (*s == ']' || *s == ')' || *s == '}')
			depth--;
		else if ((*s == ',' && depth == 0) || !*s) {
			char *e = s;
			int last = !*s;
			while (e > start && (e[-1] == ' ' || e[-1] == '\t'))
				e--;
			*e = 0;
			if (n < max)
				out[n] = start;
			n++;
			if (last)
				break;
			start = (char *)as_skipws(s + 1);
			s = start - 1;
		}
	}
	return n;
}

/* ── fixups and relocations ──────────────────────────────────────────── */

static uint64_t pcbase;

void
as_fix(As *a, AsBuf *out, int kind, AsVal *v)
{
	AsSec *s;
	AsFix *f;

	if (a->cap) {
		AsCap *c = a->cap;
		if (c->n == 4) {
			c->over = 1;
			return;
		}
		c->f[c->n].kind = kind;
		c->f[c->n].off = (uint32_t)out->n;
		c->f[c->n].v = *v;
		c->n++;
		return;
	}
	s = &a->secs[a->cursec];
	if (!a->final)
		return;
	if (s->nfix == s->cfix) {
		s->cfix = s->cfix ? s->cfix * 2 : 64;
		s->fix = xrealloc(s->fix, s->cfix * sizeof *s->fix);
	}
	if (pcbase + out->n > UINT32_MAX) {
		as_err(a, "section '%s' is over 4 GiB", s->name);
		return;
	}
	f = &s->fix[s->nfix++];
	f->sec = a->cursec;
	f->off = (uint32_t)(pcbase + out->n);
	f->kind = kind;
	f->v = *v;
	f->line = a->curst ? a->curst->line : 0;
}

static uint32_t
secsym(As *a, int sec)
{
	AsSec *s = &a->secs[sec];
	if (s->secsym == OBJELF_INVALID)
		s->secsym = objelf_add_symbol(a->obj, "", s->elfid, 0, 0,
			OBJELF_STB_LOCAL, 3 /* STT_SECTION */, 0);
	return s->secsym;
}

static uint32_t
elfsym(As *a, AsSym *s)
{
	uint32_t shndx;

	if (s->elfid != OBJELF_INVALID)
		return s->elfid;
	if (s->sec >= 0) {
		shndx = a->secs[s->sec].elfid;
		/* GAS: a symbol defined in a TLS section is STT_TLS, also
		 * when typed @object */
		if ((a->secs[s->sec].flags & 0x400) && (s->type == OBJELF_STT_NOTYPE
		|| s->type == OBJELF_STT_OBJECT))
			s->type = 6;
	} else if (s->sec == AS_SEC_ABS)
		shndx = OBJELF_SHN_ABS;
	else if (s->sec == AS_SEC_COMMON)
		shndx = 0xfff2;
	else
		shndx = OBJELF_SHN_UNDEF;
	s->elfid = objelf_add_symbol(a->obj, s->name, shndx,
		s->sec == AS_SEC_COMMON ? s->align : s->off,
		s->size, s->bind, s->type, s->other);
	return s->elfid;
}


int
as_reloc(As *a, AsSec *sec, uint64_t off, uint32_t type, AsSym *s,
	int64_t addend, int64_t *inplace)
{
	uint32_t id;
	int rela = a->arch->target().rela;

	if (s && !s->defined && s->sec == AS_SEC_UNDEF) {
		if (is_temp(s->name))
			return as_err(a, "undefined local label '%s'", s->name);
		if (s->bind == OBJELF_STB_LOCAL)
			s->bind = OBJELF_STB_GLOBAL;
	}
	if (s && s->defined && s->sec >= 0 && as_sym_local(s) && s->used != 2) {
		id = secsym(a, s->sec);
		addend += (int64_t)s->off;
	} else if (s)
		id = elfsym(a, s);
	else
		id = OBJELF_INVALID; /* the null symbol (R_RISCV_RELAX) */
	if (s && id == OBJELF_INVALID)
		return as_err(a, "cannot create symbol '%s'", s->name);
	if (inplace)
		*inplace = addend;
	/* the section's bytes are objelf's already (write_object): its
	 * relocations go straight to it, in the order they are made */
	if (objelf_add_reloc(a->obj, sec->elfid, off, id, type,
		rela ? addend : 0) != 0)
		return as_err(a, "cannot add relocation at %#llx",
			(unsigned long long)off);
	return 0;
}

static int
flush_relocs(As *a)
{
	(void)a;
	return 0;
}

static void
put_le(uint8_t *p, int size, uint64_t x)
{
	int i;
	for (i = 0; i < size; i++)
		p[i] = (uint8_t)(x >> (8 * i));
}

/* core-owned data fixups have kind = -size */
static int
data_fixup(As *a, AsSec *sec, AsFix *f)
{
	int size = -f->kind;
	uint8_t *p = sec->data.p + f->off;
	AsVal v = f->v;
	int64_t add;
	int pcrel = 0;
	int type;

	/* targets with linker relaxation keep differences of code labels
	 * as relocation pairs; labels in a non-code section fold (GAS's
	 * TC_FORCE_RELOCATION_SUB_SAME) */
	if (v.sub && a->arch->diffreloc
	&& !(v.add && v.add->defined && v.sub->defined && v.add->sec == v.sub->sec
		&& v.add->sec >= 0
		&& !(a->secs[v.add->sec].flags & OBJELF_SHF_EXECINSTR)))
		return a->arch->diffreloc(a, sec, f->off, size, &v);
	if (val_isconst(&v)) {
		put_le(p, size, (uint64_t)v.off);
		return 0;
	}
	if (v.sub) {
		/* add - sub where sub is in this section: PC-relative */
		if (!v.sub->defined || v.sub->sec != f->sec || !v.add)
			return as_err(a, "unsupported symbol difference in data");
		v.off += (int64_t)(f->off - v.sub->off);
		pcrel = 1;
	}
	if (!v.add)
		return as_err(a, "bad data expression");
	type = a->arch->datareloc(size, pcrel);
	if (type < 0)
		return as_err(a, "no %d-byte %s data relocation", size,
			pcrel ? "pc-relative" : "absolute");
	if (as_reloc(a, sec, f->off, (uint32_t)type, v.add, v.off, &add))
		return -1;
	put_le(p, size, a->arch->target().rela ? 0 : (uint64_t)add);
	return 0;
}

/* ── statements: parse the text once ─────────────────────────────────── */

/* ── instruction parse memo ─────────────────────────────────────────── */

static uint64_t
memo_hash(const char *op, const char *args)
{
	uint64_t h = 1469598103934665603ull;
	for (; *op; op++)
		h = (h ^ (unsigned char)*op) * 1099511628211ull;
	h = (h ^ '\t') * 1099511628211ull;
	for (; *args; args++)
		h = (h ^ (unsigned char)*args) * 1099511628211ull;
	return h;
}

static int
memo_same(const char *k, const char *op, const char *args)
{
	size_t n = strlen(op);
	return !strncmp(k, op, n) && k[n] == '\t' && !strcmp(k + n + 1, args);
}

void *
as_memo_get(As *a, const char *op, const char *args)
{
	size_t i;

	if (!a->memo_cap)
		return 0;
	for (i = memo_hash(op, args) & (a->memo_cap - 1); a->memo_k[i];
	    i = (i + 1) & (a->memo_cap - 1))
		if (memo_same(a->memo_k[i], op, args))
			return a->memo_v[i];
	return 0;
}

void
as_memo_put(As *a, const char *op, const char *args, void *parsed)
{
	size_t i, j, oc, no = strlen(op), na = strlen(args);
	char **ok, *k;
	void **ov;

	if (2 * (a->memo_n + 1) > a->memo_cap) {
		ok = a->memo_k;
		ov = a->memo_v;
		oc = a->memo_cap;
		a->memo_cap = oc ? 2 * oc : 4096;
		a->memo_k = calloc(a->memo_cap, sizeof *a->memo_k);
		a->memo_v = calloc(a->memo_cap, sizeof *a->memo_v);
		if (!a->memo_k || !a->memo_v) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
		for (j = 0; j < oc; j++)
			if (ok[j]) {
				char *t = strchr(ok[j], '\t');
				*t = 0;
				i = memo_hash(ok[j], t + 1) & (a->memo_cap - 1);
				*t = '\t';
				while (a->memo_k[i])
					i = (i + 1) & (a->memo_cap - 1);
				a->memo_k[i] = ok[j];
				a->memo_v[i] = ov[j];
			}
		free(ok);
		free(ov);
	}
	k = xrealloc(0, no + na + 2);
	memcpy(k, op, no);
	k[no] = '\t';
	memcpy(k + no + 1, args, na + 1);
	for (i = memo_hash(op, args) & (a->memo_cap - 1); a->memo_k[i];
	    i = (i + 1) & (a->memo_cap - 1))
		;
	a->memo_k[i] = k;
	a->memo_v[i] = parsed;
	a->memo_n++;
}

static void as_flush(As *a);

static int
is_secswitch(const AsStmt *st)
{
	return st->kind == AS_DIR && (!strcmp(st->op, ".section")
		|| !strcmp(st->op, ".text") || !strcmp(st->op, ".data")
		|| !strcmp(st->op, ".bss") || !strcmp(st->op, ".rodata"));
}

/* a new statement starts: the one before it is complete, and a section
 * switch ends a chunk (the statements before it) */
void
as_flush_point(As *a)
{
	if (a->nst > 1 && !a->noflush && a->arch->chunked
	&& is_secswitch(&a->st[a->nst - 1]))
		as_flush(a);
}

static AsStmt *
newstmt(As *a, int kind, int line)
{
	AsStmt *s;
	as_flush_point(a);
	if (a->nst == a->cst) {
		a->cst = a->cst ? a->cst * 2 : 4096;
		a->st = xrealloc(a->st, a->cst * sizeof *a->st);
	}
	s = &a->st[a->nst++];
	memset(s, 0, sizeof *s);
	s->kind = kind;
	s->line = line;
	return s;
}

typedef struct NumLab {
	unsigned long n;
	unsigned cnt;
} NumLab;

static NumLab numlab[256];
static int nnumlab;

static unsigned *
numcount(unsigned long n)
{
	int i;
	for (i = 0; i < nnumlab; i++)
		if (numlab[i].n == n)
			return &numlab[i].cnt;
	if (nnumlab == 256)
		return 0;
	numlab[nnumlab].n = n;
	numlab[nnumlab].cnt = 0;
	return &numlab[nnumlab++].cnt;
}

/* rewrite GAS numeric label references (1f, 2b) to unique names */
static char *
rewrite_numrefs(char *args)
{
	char *p, *out = 0;
	size_t on = 0, oc = 0;
	int q = 0, any = 0;

	for (p = args; *p; p++) {
		if (q) {
			if (*p == '"') q = 0;
			continue;
		}
		if (*p == '"') { q = 1; continue; }
		if (isdigit((unsigned char)*p)
		&& (p == args || !(as_ident_char((unsigned char)p[-1])))) {
			char *e = p;
			while (isdigit((unsigned char)*e))
				e++;
			if ((*e == 'f' || *e == 'b') && !as_ident_char((unsigned char)e[1])) {
				any = 1;
				break;
			}
			p = e - 1;
		}
	}
	if (!any)
		return args;
	q = 0;
	for (p = args; *p; p++) {
		char tmp[64];
		const char *ins = 0;
		size_t ilen = 1;
		char *e = p;

		if (!q && isdigit((unsigned char)*p)
		&& (p == args || !(as_ident_char((unsigned char)p[-1])))) {
			while (isdigit((unsigned char)*e))
				e++;
			if ((*e == 'f' || *e == 'b') && !as_ident_char((unsigned char)e[1])) {
				unsigned long n = strtoul(p, 0, 10);
				unsigned *c = numcount(n);
				unsigned k = c ? *c : 0;
				if (*e == 'f')
					k++;
				snprintf(tmp, sizeof tmp, ".L__num%lu_%u", n, k);
				ins = tmp;
				ilen = strlen(tmp);
				p = e;
			}
		}
		if (*p == '"')
			q = !q;
		if (on + ilen + 2 > oc) {
			oc = (on + ilen + 2) * 2;
			out = xrealloc(out, oc);
		}
		if (ins) {
			memcpy(out + on, ins, ilen);
			on += ilen;
		} else
			out[on++] = *p;
	}
	out[on] = 0;
	free(args);
	return out;
}

static int
parse_text(As *a, const char *text, size_t len)
{
	const char *p = text, *end = text + len;
	int line = a->pline, incomment = a->pincomment;
	char *buf = 0;
	size_t bcap = 0;

	while (p < end) {
		const char *nl = memchr(p, '\n', end - p);
		size_t n = nl ? (size_t)(nl - p) : (size_t)(end - p);
		size_t i, o = 0;
		int q = 0;
		char *s;

		line++;
		if (n + 1 > bcap) {
			bcap = (n + 1) * 2;
			buf = xrealloc(buf, bcap);
		}
		/* strip comments, keep strings; ';' separates statements */
		for (i = 0; i < n; i++) {
			char c = p[i];
			if (incomment) {
				if (c == '*' && i + 1 < n && p[i+1] == '/') {
					incomment = 0;
					i++;
				}
				continue;
			}
			if (q) {
				buf[o++] = c;
				if (c == '\\' && i + 1 < n)
					buf[o++] = p[++i];
				else if (c == '"')
					q = 0;
				continue;
			}
			if (c == '"') {
				q = 1;
				buf[o++] = c;
				continue;
			}
			if (c == '/' && i + 1 < n && p[i+1] == '*') {
				incomment = 1;
				i++;
				continue;
			}
			if (c == '/' && i + 1 < n && p[i+1] == '/')
				break;
			if (c == '#' && i == 0)
				break; /* GAS: '#' opening a line is a comment everywhere */
			if (c == '#' && (a->arch->name[0] == 'a' && a->arch->name[1] == 'm'))
				break; /* amd64 line comment */
			if (c == '#' && a->arch->name[0] == 'r' && (o == 0 || buf[o-1] == ' ' || buf[o-1] == '\t'))
				break; /* rv64 line comment */
			if (c == '@' && a->arch->name[0] == 'a' && a->arch->name[3] == '3'
			&& (o == 0 || buf[o-1] == ' ' || buf[o-1] == '\t'))
				break; /* arm32 line comment */
			if (c == ';')
				c = '\n';
			buf[o++] = c;
		}
		buf[o] = 0;
		p = nl ? nl + 1 : end;

		for (s = buf; s && *s; ) {
			char *stmt = s, *nx = strchr(s, '\n');
			if (nx) {
				*nx = 0;
				s = nx + 1;
			} else
				s = 0;
			for (;;) {
				char *t = (char *)as_skipws(stmt), *e;
				if (!*t)
					break;
				/* labels */
				e = t;
				if (*e == '"') {
					char *qe = strchr(e + 1, '"');
					if (qe && qe[1] == ':') {
						AsStmt *ls = newstmt(a, AS_LABEL, line);
						ls->op = as_dupn(e + 1, qe - e - 1);
						ls->args = "";
						ls->ownstr = 1;
						stmt = qe + 2;
						continue;
					}
				}
				if (isdigit((unsigned char)*e)) {
					while (isdigit((unsigned char)*e))
						e++;
					if (*e == ':') {
						unsigned long nl2 = strtoul(t, 0, 10);
						unsigned *c = numcount(nl2);
						char tmp[64];
						AsStmt *ls;
						if (!c) {
							as_err(a, "too many numeric labels");
							return -1;
						}
						++*c;
						snprintf(tmp, sizeof tmp, ".L__num%lu_%u", nl2, *c);
						ls = newstmt(a, AS_LABEL, line);
						ls->op = as_dupn(tmp, strlen(tmp));
						ls->args = "";
						ls->ownstr = 1;
						stmt = e + 1;
						continue;
					}
					e = t;
				}
				if (as_ident_start((unsigned char)*e)) {
					while (as_ident_char((unsigned char)*e))
						e++;
					if (*e == ':' && e[1] != ':') {
						AsStmt *ls = newstmt(a, AS_LABEL, line);
						ls->op = as_dupn(t, e - t);
						ls->args = "";
						ls->ownstr = 1;
						stmt = e + 1;
						continue;
					}
				}
				/* op + args */
				{
					char *op = t, *ae;
					AsStmt *st;
					e = t;
					while (*e && *e != ' ' && *e != '\t')
						e++;
					st = newstmt(a, *op == '.' ? AS_DIR : AS_INSN, line);
					st->op = as_dupn(op, e - op);
					st->ownstr = 1;
					e = (char *)as_skipws(e);
					ae = e + strlen(e);
					while (ae > e && (ae[-1] == ' ' || ae[-1] == '\t' || ae[-1] == '\r'))
						ae--;
					st->args = as_dupn(e, ae - e);
					if (st->kind == AS_INSN
					|| !strcmp(st->op, ".word") || !strcmp(st->op, ".quad")
					|| !strcmp(st->op, ".int") || !strcmp(st->op, ".long"))
						st->args = rewrite_numrefs(st->args);
				}
				break;
			}
		}
	}
	free(buf);
	a->pline = line;
	a->pincomment = incomment;
	return a->errors ? -1 : 0;
}

/* ── sections ────────────────────────────────────────────────────────── */

static int const_arg(As *a, const char *s, int64_t *x);

static int
find_secg(As *a, const char *name, const char *group)
{
	int i;
	for (i = 0; i < a->nsec; i++)
		if (!strcmp(a->secs[i].name, name)
		&& (a->secs[i].group ? group && !strcmp(a->secs[i].group, group)
			: !group))
			return i;
	return -1;
}

static int
find_sec(As *a, const char *name)
{
	return find_secg(a, name, 0);
}

static void
touch_sec(As *a, int i)
{
	if (a->secs[i].intch)
		return;
	a->secs[i].intch = 1;
	if (a->ntch == a->ctch) {
		a->ctch = a->ctch ? 2 * a->ctch : 64;
		a->tch = xrealloc(a->tch, a->ctch * sizeof *a->tch);
	}
	a->tch[a->ntch++] = i;
}

static void
set_section(As *a, int i)
{
	if (i != a->cursec)
		a->prevsec = a->cursec;
	a->cursec = i;
	if (a->flushing)
		touch_sec(a, i);
}

static int
add_sec(As *a, const char *name, uint32_t type, uint64_t flags)
{
	AsSec *s;
	if (a->nsec == a->csec) {
		a->csec = a->csec ? a->csec * 2 : 64;
		a->secs = xrealloc(a->secs, a->csec * sizeof *a->secs);
	}
	s = &a->secs[a->nsec];
	memset(s, 0, sizeof *s);
	s->name = as_dupn(name, strlen(name));
	s->type = type;
	s->flags = flags;
	s->align = 1;
	s->elfid = OBJELF_INVALID;
	s->secsym = OBJELF_INVALID;
	s->mapstate = -1;
	s->base.mapstate = -1;
	s->base.obused = GAS_FRAGHDR;
	s->base.obcap = GAS_CHUNK - GAS_CHUNKHDR;
	return a->nsec++;
}

static void
default_flags(const char *name, uint32_t *type, uint64_t *flags)
{
	*type = OBJELF_SHT_PROGBITS;
	*flags = 0;
	if (!strncmp(name, ".text", 5))
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_EXECINSTR;
	else if (!strncmp(name, ".rodata", 7))
		*flags = OBJELF_SHF_ALLOC;
	else if (!strncmp(name, ".data", 5))
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE;
	else if (!strncmp(name, ".bss", 4)) {
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE;
		*type = OBJELF_SHT_NOBITS;
	} else if (!strncmp(name, ".tdata", 6))
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE | 0x400;
	else if (!strncmp(name, ".tbss", 5)) {
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE | 0x400;
		*type = OBJELF_SHT_NOBITS;
	} else if (!strncmp(name, ".init_array", 11)) {
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE;
		*type = 14;
	} else if (!strncmp(name, ".fini_array", 11)) {
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE;
		*type = 15;
	} else if (!strncmp(name, ".preinit_array", 14)) {
		*flags = OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE;
		*type = 16;
	} else if (!strncmp(name, ".note", 5) && strcmp(name, ".note.GNU-stack"))
		*type = OBJELF_SHT_NOTE;
}

static int
switch_section_args(As *a, const char *text)
{
	char *args = as_dupn(text, strlen(text));
	char *f[6], *name, *group = 0;
	int n = as_split(args, f, 6), i, k, comdat = 0, merge = 0;
	uint32_t type;
	uint64_t flags, entsize = 0;

	if (n < 1) {
		free(args);
		return as_err(a, ".section needs a name");
	}
	name = f[0];
	if (*name == '"') {
		name++;
		name[strlen(name) - 1] = 0;
	}
	default_flags(name, &type, &flags);
	if (n >= 2) {
		char *fl = f[1];
		if (*fl != '"') {
			free(args);
			return as_err(a, "bad section flags");
		}
		flags = 0;
		for (fl++; *fl && *fl != '"'; fl++)
			switch (*fl) {
			case 'a': flags |= OBJELF_SHF_ALLOC; break;
			case 'w': flags |= OBJELF_SHF_WRITE; break;
			case 'x': flags |= OBJELF_SHF_EXECINSTR; break;
			case 'T': flags |= 0x400; break;
			case 'M': flags |= 0x10; merge = 1; break;
			case 'S': flags |= 0x20; break;
			case 'G': flags |= OBJELF_SHF_GROUP; break;
			case 'R': flags |= 0x200000; break; /* SHF_GNU_RETAIN */
			case 'e': flags |= 0x80000000u; break; /* SHF_EXCLUDE */
			default:
				free(args);
				return as_err(a, "unsupported section flag '%c'", *fl);
			}
	}
	k = 2;
	if (n > k) {
		char *t = f[k++];
		if (*t == '@' || *t == '%')
			t++;
		if (!strcmp(t, "progbits"))
			type = OBJELF_SHT_PROGBITS;
		else if (!strcmp(t, "nobits"))
			type = OBJELF_SHT_NOBITS;
		else if (!strcmp(t, "note"))
			type = OBJELF_SHT_NOTE;
		else if (!strcmp(t, "init_array"))
			type = 14;
		else if (!strcmp(t, "fini_array"))
			type = 15;
		else if (!strcmp(t, "preinit_array"))
			type = 16;
		else {
			free(args);
			return as_err(a, "unsupported section type '%s'", f[k - 1]);
		}
	} else if (merge || (flags & OBJELF_SHF_GROUP)) {
		free(args);
		return as_err(a, "section flags need a section type");
	}
	if (type >= 14 && type <= 16) /* init/fini arrays hold pointers */
		entsize = a->arch->elfclass64 ? 8 : 4;
	if (merge) {
		int64_t es;
		if (n <= k || const_arg(a, f[k++], &es) || es <= 0) {
			free(args);
			return a->errors ? -1 : as_err(a, "'M' section needs an entry size");
		}
		entsize = (uint64_t)es;
	}
	if (flags & OBJELF_SHF_GROUP) {
		if (n <= k) {
			free(args);
			return as_err(a, "'G' section needs a group name");
		}
		group = f[k++];
		if (n > k) {
			if (strcmp(f[k], "comdat")) {
				free(args);
				return as_err(a, "bad group linkage '%s'", f[k]);
			}
			comdat = 1;
			k++;
		}
	}
	if (n > k) {
		free(args);
		return as_err(a, "junk after .section operands");
	}
	i = find_secg(a, name, group);
	if (i < 0) {
		i = add_sec(a, name, type, flags);
		a->secs[i].entsize = entsize;
		if (group) {
			a->secs[i].group = as_dupn(group, strlen(group));
			a->secs[i].comdat = (uint8_t)comdat;
			as_sym(a, group);
		}
	} else if (n >= 2 && a->secs[i].flags != flags) {
		free(args);
		return as_err(a, "section '%s' changed flags", name);
	}
	free(args);
	set_section(a, i);
	return 0;
}

static int
switch_section(As *a, AsStmt *st)
{
	return switch_section_args(a, st->args);
}

/* ── directives ──────────────────────────────────────────────────────── */

static int
data_values(As *a, AsStmt *st, int size, AsBuf *out)
{
	char *args = as_dupn(st->args, strlen(st->args));
	char *v[512];
	char **vp = v;
	int n = as_split(args, v, 512), i;

	if (n > 512) {
		vp = xmalloc(n * sizeof *vp);
		free(args);
		args = as_dupn(st->args, strlen(st->args));
		as_split(args, vp, n);
	}
	if (!a->final) {
		buf_zero(out, (size_t)n * size);
		goto done;
	}
	for (i = 0; i < n; i++) {
		AsVal val;
		uint8_t b[8];
		if (as_expr_all(a, vp[i], &val))
			break;
		if (!(val.sub && a->arch->diffreloc) && val_isconst(&val)) {
			put_le(b, size, (uint64_t)val.off);
			as_bytes(out, b, size);
		} else {
			as_fix(a, out, -size, &val);
			buf_zero(out, size);
		}
	}
done:
	if (vp != v)
		free(vp);
	free(args);
	return 0;
}

static int
string_values(As *a, AsStmt *st, int zero, AsBuf *out)
{
	const char *p = st->args;

	for (;;) {
		p = as_skipws(p);
		if (*p != '"')
			return as_err(a, "expected string");
		for (p++; *p && *p != '"'; p++) {
			int c = (unsigned char)*p;
			if (c == '\\') {
				p++;
				switch (*p) {
				case 'n': c = '\n'; break;
				case 't': c = '\t'; break;
				case 'r': c = '\r'; break;
				case 'b': c = '\b'; break;
				case 'f': c = '\f'; break;
				case 'v': c = '\v'; break;
				case 'a': c = '\a'; break;
				case '\\': c = '\\'; break;
				case '"': c = '"'; break;
				case '\'': c = '\''; break;
				case 'x': case 'X': {
					int k = 0;
					c = 0;
					while (isxdigit((unsigned char)p[1])) {
						p++;
						c = c * 16 + (isdigit((unsigned char)*p) ? *p - '0'
							: (tolower((unsigned char)*p) - 'a' + 10));
						k++;
					}
					if (!k)
						return as_err(a, "bad \\x escape");
					c &= 0xff;
					break;
				}
				default:
					if (*p >= '0' && *p <= '7') {
						int k = 0;
						c = 0;
						while (k < 3 && *p >= '0' && *p <= '7') {
							c = c * 8 + (*p - '0');
							p++;
							k++;
						}
						p--;
						c &= 0xff;
					} else
						return as_err(a, "bad string escape '\\%c'", *p);
				}
			}
			as_b8(out, (uint8_t)c);
		}
		if (*p != '"')
			return as_err(a, "unterminated string");
		if (zero)
			as_b8(out, 0);
		p = as_skipws(p + 1);
		if (*p == ',') {
			p++;
			continue;
		}
		if (*p)
			return as_err(a, "junk after string");
		return 0;
	}
}

static int
const_arg(As *a, const char *s, int64_t *x)
{
	AsVal v;
	if (as_expr_all(a, s, &v))
		return -1;
	if (!as_const(a, &v, x))
		return as_err(a, "expected a constant");
	return 0;
}

static int
do_align(As *a, AsStmt *st, int pow2, AsBuf *out)
{
	char *args = as_dupn(st->args, strlen(st->args));
	char *f[3];
	int n = as_split(args, f, 3);
	int64_t al, fill = -1, max = -1;
	AsSec *s = &a->secs[a->cursec];
	uint64_t pc = as_pc(a), pad;

	if (n < 1 || const_arg(a, f[0], &al))
		goto bad;
	if (n >= 2 && *f[1] && const_arg(a, f[1], &fill))
		goto bad;
	if (n >= 3 && const_arg(a, f[2], &max))
		goto bad;
	if (pow2) {
		if (al < 0 || al > 30)
			goto bad;
		al = (int64_t)1 << al;
	}
	if (al <= 0 || (al & (al - 1))) {
		as_err(a, "alignment %lld is not a power of two", (long long)al);
		goto bad;
	}
	free(args);
	if ((uint64_t)al > s->align)
		s->align = al;
	pad = (uint64_t)(-pc) & (uint64_t)(al - 1);
	/* GAS: frag_align_code reserves MAX_MEM_FOR_RS_ALIGN_CODE (7 on
	 * RISC-V, without linker relaxation), frag_align one byte */
	if (max >= 0 && pad > (uint64_t)max) {
		as_gas_var(a, fill < 0 && (s->flags & OBJELF_SHF_EXECINSTR) ? 7 : 1,
			pc, pc);
		return 0;
	}
	as_gas_var(a, fill < 0 && (s->flags & OBJELF_SHF_EXECINSTR) ? 7 : 1,
		pc, pc + pad);
	s->region++;
	s->frag++;
	if (fill < 0 && (s->flags & OBJELF_SHF_EXECINSTR) && a->arch->codepad)
		a->arch->codepad(a, out, pc, pad);
	else {
		buf_reserve(out, pad);
		memset(out->p + out->n, fill < 0 ? 0 : (int)fill, pad);
		out->n += pad;
	}
	return 0;
bad:
	free(args);
	return a->errors ? -1 : as_err(a, "bad alignment directive");
}

static int
sym_list(As *a, AsStmt *st, int what)
{
	char *args = as_dupn(st->args, strlen(st->args));
	char *f[64];
	int n = as_split(args, f, 64), i;

	for (i = 0; i < n && i < 64; i++) {
		AsSym *s = as_sym(a, f[i]);
		switch (what) {
		case 'g':
			if (s->bind != OBJELF_STB_WEAK)
				s->bind = OBJELF_STB_GLOBAL;
			break;
		case 'w': s->bind = OBJELF_STB_WEAK; break;
		case 'h': s->other = 2; break;
		case 'p': s->other = 3; break;
		case 'i': s->other = 1; break;
		case 'l': s->bind = OBJELF_STB_LOCAL; break;
		}
	}
	free(args);
	return 0;
}

static int
directive(As *a, AsStmt *st, AsBuf *out)
{
	const char *d = st->op;
	int ws = a->arch->wordsize;

	if (a->arch->directive) {
		int r = a->arch->directive(a, st, out, a->final);
		if (r)
			return r < 0 ? -1 : 0;
	}
	{
		int r = as_dwarf_directive(a, st);
		if (r)
			return r < 0 ? -1 : 0;
	}
	if (!strcmp(d, ".section"))
		return switch_section(a, st);
	if (!strcmp(d, ".text") || !strcmp(d, ".data") || !strcmp(d, ".bss")) {
		int i = find_sec(a, d);
		if (i < 0) {
			uint32_t t;
			uint64_t f;
			default_flags(d, &t, &f);
			i = add_sec(a, d, t, f);
		}
		set_section(a, i);
		return 0;
	}
	if (!strcmp(d, ".pushsection")) {
		if (a->nsecstack == (int)(sizeof a->secstack / sizeof a->secstack[0]))
			return as_err(a, ".pushsection nested too deeply");
		a->secstack[a->nsecstack++] = a->cursec;
		return switch_section_args(a, st->args);
	}
	if (!strcmp(d, ".popsection")) {
		if (!a->nsecstack)
			return as_err(a, ".popsection without .pushsection");
		set_section(a, a->secstack[--a->nsecstack]);
		return 0;
	}
	if (!strcmp(d, ".previous")) {
		set_section(a, a->prevsec);
		return 0;
	}
	if (!strcmp(d, ".byte"))
		return data_values(a, st, 1, out);
	if (!strcmp(d, ".short") || !strcmp(d, ".hword") || !strcmp(d, ".2byte")
	|| !strcmp(d, ".value"))
		return data_values(a, st, 2, out);
	if (!strcmp(d, ".int") || !strcmp(d, ".long") || !strcmp(d, ".4byte"))
		return data_values(a, st, 4, out);
	if (!strcmp(d, ".word"))
		return data_values(a, st, ws, out);
	if (!strcmp(d, ".quad") || !strcmp(d, ".8byte") || !strcmp(d, ".xword")
	|| !strcmp(d, ".dword"))
		return data_values(a, st, 8, out);
	if (!strcmp(d, ".ascii"))
		return string_values(a, st, 0, out);
	if (!strcmp(d, ".asciz") || !strcmp(d, ".string"))
		return string_values(a, st, 1, out);
	if (!strcmp(d, ".zero") || !strcmp(d, ".skip") || !strcmp(d, ".space")) {
		char *args = as_dupn(st->args, strlen(st->args));
		char *f[2];
		int n = as_split(args, f, 2);
		int64_t cnt, fill = 0;
		if (n < 1 || const_arg(a, f[0], &cnt)
		|| (n > 1 && const_arg(a, f[1], &fill)) || cnt < 0) {
			free(args);
			return a->errors ? -1 : as_err(a, "bad %s", d);
		}
		free(args);
		buf_reserve(out, cnt);
		memset(out->p + out->n, (int)fill, cnt);
		out->n += cnt;
		if (cnt) {
			a->secs[a->cursec].frag++; /* GAS: an rs_fill fragment */
			as_gas_var(a, 1, as_pc(a), as_pc(a) + out->n);
		}
		return 0;
	}
	if (!strcmp(d, ".fill")) {
		char *args = as_dupn(st->args, strlen(st->args));
		char *f[3];
		int n = as_split(args, f, 3);
		int64_t rep, size = 1, val = 0, i;
		uint8_t b[8];
		if (n < 1 || const_arg(a, f[0], &rep)
		|| (n > 1 && const_arg(a, f[1], &size))
		|| (n > 2 && const_arg(a, f[2], &val)) || rep < 0 || size < 0) {
			free(args);
			return a->errors ? -1 : as_err(a, "bad .fill");
		}
		free(args);
		if (size > 8)
			size = 8;
		/* GAS: values wider than 4 bytes take the high bytes as 0 */
		put_le(b, (int)size, size > 4 ? (uint64_t)(uint32_t)val : (uint64_t)val);
		for (i = 0; i < rep; i++)
			as_bytes(out, b, size);
		if (rep && size) {
			a->secs[a->cursec].frag++; /* GAS: an rs_fill fragment */
			as_gas_var(a, (size_t)size, as_pc(a), as_pc(a) + out->n);
		}
		return 0;
	}
	if (!strcmp(d, ".balign"))
		return do_align(a, st, 0, out);
	if (!strcmp(d, ".p2align"))
		return do_align(a, st, 1, out);
	if (!strcmp(d, ".align"))
		return do_align(a, st, a->arch->alignpow2, out);
	if (!strcmp(d, ".globl") || !strcmp(d, ".global"))
		return sym_list(a, st, 'g');
	if (!strcmp(d, ".weak"))
		return sym_list(a, st, 'w');
	if (!strcmp(d, ".hidden"))
		return sym_list(a, st, 'h');
	if (!strcmp(d, ".protected"))
		return sym_list(a, st, 'p');
	if (!strcmp(d, ".internal"))
		return sym_list(a, st, 'i');
	if (!strcmp(d, ".local"))
		return sym_list(a, st, 'l');
	if (!strcmp(d, ".type")) {
		char *args = as_dupn(st->args, strlen(st->args));
		char *f[2];
		int n = as_split(args, f, 2);
		AsSym *s;
		const char *t;
		if (n != 2) {
			free(args);
			return as_err(a, "bad .type");
		}
		s = as_sym(a, f[0]);
		t = f[1];
		if (*t == '@' || *t == '%' || *t == '#')
			t++;
		if (!strcmp(t, "function"))
			s->type = OBJELF_STT_FUNC;
		else if (!strcmp(t, "object"))
			s->type = OBJELF_STT_OBJECT;
		else if (!strcmp(t, "tls_object"))
			s->type = 6;
		else if (!strcmp(t, "notype"))
			s->type = OBJELF_STT_NOTYPE;
		else {
			free(args);
			return as_err(a, "unsupported symbol type '%s'", f[1]);
		}
		free(args);
		return 0;
	}
	if (!strcmp(d, ".size")) {
		char *args, *f[2];
		int n;
		int64_t x;
		AsSym *s;
		if (!a->final)
			return 0;
		args = as_dupn(st->args, strlen(st->args));
		n = as_split(args, f, 2);
		if (n != 2) {
			free(args);
			return as_err(a, "bad .size");
		}
		s = as_sym(a, f[0]);
		if (const_arg(a, f[1], &x)) {
			free(args);
			return -1;
		}
		s->size = (uint64_t)x;
		s->sizeset = 1;
		free(args);
		return 0;
	}
	if (!strcmp(d, ".comm") || !strcmp(d, ".lcomm")) {
		char *args = as_dupn(st->args, strlen(st->args));
		char *f[3];
		int n = as_split(args, f, 3);
		int64_t size, al = 1;
		AsSym *s;
		if (n < 2 || const_arg(a, f[1], &size)
		|| (n > 2 && const_arg(a, f[2], &al))) {
			free(args);
			return a->errors ? -1 : as_err(a, "bad .comm");
		}
		s = as_sym(a, f[0]);
		if (!strcmp(d, ".lcomm")) {
			/* GAS allocates .lcomm in .bss subsection 1: after
			 * everything placed in .bss directly. Without an explicit
			 * alignment it aligns by size, up to 8. */
			AsLcomm *l;
			free(args);
			if (size < 0 || al <= 0 || (al & (al - 1)))
				return as_err(a, "bad .lcomm");
			if (n < 3)
				al = size >= 8 ? 8 : size >= 4 ? 4 : size >= 2 ? 2 : 1;
			if (a->pass == 0 && s->defined)
				return as_err(a, "symbol '%s' redefined", s->name);
			if (a->nlcomm == a->clcomm) {
				a->clcomm = a->clcomm ? a->clcomm * 2 : 16;
				a->lcomm = xrealloc(a->lcomm, a->clcomm * sizeof *a->lcomm);
			}
			l = &a->lcomm[a->nlcomm++];
			l->sym = s;
			l->size = (uint64_t)size;
			l->align = (uint64_t)al;
			return 0;
		}
		s->sec = AS_SEC_COMMON;
		s->size = size;
		s->align = al;
		if (s->bind == OBJELF_STB_LOCAL)
			s->bind = OBJELF_STB_GLOBAL;
		if (s->type == OBJELF_STT_NOTYPE)
			s->type = OBJELF_STT_OBJECT;
		free(args);
		return 0;
	}
	if (!strcmp(d, ".abort"))
		return as_err(a, ".abort: %s", st->args);
	if (!strcmp(d, ".ident"))
		return 0;
	return as_err(a, "unsupported directive '%s'", d);
}

/* ── build attributes ──────────────────────────────────────────────── */

AsAttr *
as_attr_get(As *a, unsigned tag)
{
	size_t i;
	for (i = 0; i < a->nattr; i++)
		if (a->attr[i].tag == tag)
			return &a->attr[i];
	return 0;
}

static AsAttr *
attr_slot(As *a, unsigned tag)
{
	AsAttr *t = as_attr_get(a, tag);
	size_t i;

	if (t) {
		free(t->sval);
		t->sval = 0;
		return t;
	}
	if (a->nattr == a->cattr) {
		a->cattr = a->cattr ? a->cattr * 2 : 16;
		a->attr = xrealloc(a->attr, a->cattr * sizeof *a->attr);
	}
	for (i = a->nattr; i > 0 && a->attr[i - 1].tag > tag; i--)
		a->attr[i] = a->attr[i - 1];
	a->nattr++;
	t = &a->attr[i];
	memset(t, 0, sizeof *t);
	t->tag = tag;
	return t;
}

void
as_attr_int(As *a, unsigned tag, uint64_t v)
{
	AsAttr *t = attr_slot(a, tag);
	t->isstr = 0;
	t->ival = v;
}

void
as_attr_str(As *a, unsigned tag, const char *v)
{
	AsAttr *t = attr_slot(a, tag);
	t->isstr = 1;
	t->sval = as_dupn(v, strlen(v));
}

char *
as_string_arg(As *a, const char *s)
{
	AsStmt tmp;
	AsBuf b = {0};

	memset(&tmp, 0, sizeof tmp);
	tmp.args = (char *)s;
	if (string_values(a, &tmp, 1, &b)) {
		free(b.p);
		return 0;
	}
	return (char *)b.p;
}

static void
uleb(AsBuf *b, uint64_t x)
{
	do {
		uint8_t c = x & 0x7f;
		x >>= 7;
		as_b8(b, c | (x ? 0x80 : 0));
	} while (x);
}

/* 'A', then one vendor subsection holding one Tag_File (1) subsubsection */
static int
write_attributes(As *a)
{
	AsBuf body = {0}, out = {0};
	size_t i, vlen;
	uint32_t sec;
	int r = 0;

	if (!a->arch->attrsec || !a->nattr)
		return 0;
	/* GAS leaves out attributes at their default (0 or ""); the AEABI
	 * wants Tag_conformance first */
	for (i = 0; i <= a->nattr; i++) {
		AsAttr *t = i ? &a->attr[i - 1] : as_attr_get(a, a->arch->attrfirst);
		if (!t || (i && a->arch->attrfirst && t->tag == a->arch->attrfirst)
		|| (t->isstr ? !*t->sval : !t->ival))
			continue;
		uleb(&body, t->tag);
		if (t->isstr)
			as_bytes(&body, t->sval, strlen(t->sval) + 1);
		else
			uleb(&body, t->ival);
	}
	vlen = strlen(a->arch->attrvendor) + 1;
	as_b8(&out, 'A');
	as_b32(&out, (uint32_t)(4 + vlen + 5 + body.n));
	as_bytes(&out, a->arch->attrvendor, vlen);
	as_b8(&out, 1);
	as_b32(&out, (uint32_t)(5 + body.n));
	as_bytes(&out, body.p, body.n);
	sec = objelf_add_section(a->obj, a->arch->attrsec, 0x70000003, 0, 1, 0);
	if (sec == OBJELF_INVALID || objelf_append(a->obj, sec, out.p, out.n))
		r = as_err(a, "cannot write %s", a->arch->attrsec);
	free(body.p);
	free(out.p);
	return r;
}

/* ── passes ──────────────────────────────────────────────────────────── */

static int run_pass(As *a);

/* directives a flushed chunk may hold: their effect is on its own
 * sections, symbols and DWARF/CFI rows, and nothing they compute can
 * change once later statements are seen (as_undefreads checks values) */
static int
flushable_dir(const char *d)
{
	static const char *ok[] = {
		".section", ".text", ".data", ".bss", ".rodata",
		".balign", ".p2align", ".align",
		".globl", ".global", ".weak", ".hidden", ".protected",
		".internal", ".type", ".size", ".loc", ".file",
		".byte", ".2byte", ".4byte", ".8byte", ".short", ".hword",
		".word", ".long", ".int", ".quad", ".xword", ".dword",
		".ascii", ".asciz", ".string", ".zero", ".fill", ".skip",
		".space", ".option",
	};
	size_t i;

	if (!strncmp(d, ".cfi_", 5))
		return 1;
	for (i = 0; i < sizeof ok / sizeof ok[0]; i++)
		if (!strcmp(d, ok[i]))
			return 1;
	return 0;
}

static void
free_stmt(AsStmt *st)
{
	if (st->kind == AS_RAW)
		free(st->raw);
	if (st->ownstr) {
		free(st->op);
		if (st->kind != AS_LABEL)
			free(st->args);
	}
}

/*
 * Lay out and encode the statements before the last one (a section
 * switch, which starts the next chunk), as as_close does the whole file,
 * and drop them: what Go's assembler does per function and what GAS
 * and LLVM MC do per instruction, so the statements of a file are not
 * all held to its end. The output does not change: a chunk is flushed
 * only while every chunk before it was, only if it holds nothing but
 * flushable_dir directives, and only if its converged layout read no
 * value of a symbol not yet placed. Else nothing is flushed from there
 * on and as_close lays the rest out as before.
 */
static void
as_flush(As *a)
{
	size_t n = a->nst - 1, i;
	int k, conv = 0;

	if (a->errors)
		return;
	for (i = 0; i < n; i++) {
		AsStmt *st = &a->st[i];
		if (st->kind == AS_DIR && !flushable_dir(st->op)) {
			a->noflush = 1;
			return;
		}
	}
	{
		size_t keep = a->nst;
		a->nst = n;         /* the passes see the chunk only */
		a->flushing = 1;
		for (a->pass = 0; a->pass < MAXPASS; a->pass++) {
			if (run_pass(a))
				break;
			if (!a->changed && a->pass > 0) {
				conv = 1;
				break;
			}
		}
		a->nst = keep;
	}
	if (!conv || a->undefread || a->nsecstack) {
		/* not this one: undo what its passes placed, and stop */
		for (i = 0; i < n; i++)
			if (a->st[i].kind == AS_LABEL) {
				AsSym *s = as_sym(a, a->st[i].op);
				s->defined = 0;
				s->lastpass = -1;
			}
		for (k = 0; k < a->ntch; k++)
			a->secs[a->tch[k]].intch = 0;
		a->ntch = 0;
		a->flushing = 0;
		a->noflush = 1;
		a->pass = 0;
		return;
	}
	a->final = 1;
	a->nst = n;
	k = run_pass(a);
	a->nst = n + 1;
	a->final = 0;
	a->flushing = 0;
	if (k || a->changed) {
		as_err(a, "flushed chunk changed its layout in the final pass");
		a->noflush = 1;
		return;
	}
	/* the sections go on from here; the chunk's labels are final */
	for (k = 0; k < a->ntch; k++) {
		AsSec *s = &a->secs[a->tch[k]];
		s->intch = 0;
		s->base.size = s->size;
		s->base.datan = s->data.n;
		s->base.nfix = s->nfix;
		s->base.mapstate = s->mapstate;
		s->base.region = s->region;
		s->base.frag = s->frag;
		s->base.fragaddr = s->fragaddr;
		s->base.obused = s->obused;
		s->base.obcap = s->obcap;
	}
	a->ntch = 0;
	a->bcursec = a->cursec;
	if (a->arch->flushed)
		a->arch->flushed(a);
	for (i = 0; i < n; i++) {
		if (a->st[i].kind == AS_LABEL)
			as_sym(a, a->st[i].op)->flushed = 1;
		free_stmt(&a->st[i]);
	}
	a->st[0] = a->st[n];
	a->nst = 1;
	a->pass = 0;
}

static int
run_pass(As *a)
{
	size_t i;
	AsBuf scratch = {0}, rawbuf = {0};
	int k;

	if (a->flushing)
		touch_sec(a, a->bcursec);
	for (k = 0; k < (a->flushing ? a->ntch : a->nsec); k++) {
		/* from the start, or where the flushed chunks left it (a
		 * chunk's passes touch only its own sections) */
		AsSec *s = &a->secs[a->flushing ? a->tch[k] : k];
		s->size = s->base.size;
		s->data.n = s->base.datan;
		s->nfix = s->base.nfix;
		s->mapstate = s->base.mapstate;
		s->region = s->base.region;
		s->frag = s->base.frag;
		s->fragaddr = s->base.fragaddr;
		s->obused = s->base.obused;  /* the section's first frag */
		s->obcap = s->base.obcap;
	}
	a->cursec = a->bcursec;
	a->undefread = 0;
	as_undefreads = 0;
	a->prevsec = a->cursec;
	a->nsecstack = 0;
	a->nlcomm = 0;
	a->changed = 0;
	if (a->arch->begin)
		a->arch->begin(a, a->final);
	for (i = 0; i < a->nst; i++) {
		AsStmt *st = &a->st[i];
		AsSec *sec;
		AsBuf *out;

		a->curst = st;
		sec = &a->secs[a->cursec];
		if (st->kind == AS_LABEL) {
			AsSym *s = as_sym(a, st->op);
			if (a->pass == 0) {
				if (s->defined)
					return as_err(a, "symbol '%s' redefined", s->name);
			}
			if (!s->defined || s->sec != a->cursec || s->off != sec->size)
				a->changed = 1;
			s->defined = 1;
			s->sec = a->cursec;
			s->off = sec->size;
			s->lastpass = a->pass;
			s->region = sec->region;
			s->fragoff = sec->size - sec->fragaddr;
			st->sec = a->cursec;
			st->addr = sec->size;
			continue;
		}
		if (st->kind == AS_INSN && a->arch->insnalign
		&& sec->align < a->arch->insnalign)
			sec->align = a->arch->insnalign; /* GAS: code sections */
		if (st->kind == AS_INSN && a->arch->insnalign
		&& sec->size % a->arch->insnalign) {
			/* GAS aligns a misplaced instruction, padding with zeros */
			uint64_t pad = a->arch->insnalign
				- sec->size % a->arch->insnalign;
			if (a->final)
				buf_zero(&sec->data, pad);
			sec->size += pad;
		}
		if (a->pass > 0 && st->sec == a->cursec)
			a->stretch = (int64_t)sec->size - (int64_t)st->addr;
		else
			a->stretch = 0;
		st->sec = a->cursec;
		st->addr = sec->size;
		pcbase = sec->size;
		a->gasdone = 0;
		if (st->kind == AS_INSN && st->fixed && !a->final && a->pass > 0
		&& !a->arch->lpool && !a->arch->gasfrags) {
			sec->size += st->size;
			continue;
		}
		out = &scratch;
		scratch.n = 0;
		if (st->kind == AS_RAW) {
			/* data bytes handed over as they are */
			out = &rawbuf;
			rawbuf.p = st->raw;
			rawbuf.n = st->size;
			rawbuf.cap = st->size;
		} else if (st->kind == AS_INSN) {
			if (sec->type == OBJELF_SHT_NOBITS)
				return as_err(a, "instruction in a NOBITS section");
			st->fixed = 1;
			as_dwarf_insn(a);
			if (a->arch->insn(a, st, out, a->final))
				return -1;
			if (st->varfrag == 1)
				sec->frag++;
		} else {
			if (directive(a, st, out))
				return -1;
			/* the directive may have switched sections */
			if (st->sec != a->cursec) {
				if (out->n)
					return as_err(a, "data emitted by a section switch");
				continue;
			}
		}
		if (st->kind == AS_INSN && a->pass > 0 && out->n != st->size)
			a->changed = 1;
		st->size = (uint32_t)out->n;
		if (a->final && out->n) {
			if (sec->type == OBJELF_SHT_NOBITS) {
				size_t j;
				for (j = 0; j < out->n; j++)
					if (out->p[j])
						return as_err(a, "non-zero data in NOBITS section");
			} else
				as_bytes(&sec->data, out->p, out->n);
		}
		if (!a->gasdone && out->n)
			as_gas_more(a, out->n, sec->size);   /* data: one frag_more */
		sec->size += out->n;
	}
	a->curst = 0;
	if (a->nlcomm) {
		AsSec *bss = &a->secs[find_sec(a, ".bss")];
		int bi = find_sec(a, ".bss");
		size_t j;
		for (j = 0; j < a->nlcomm; j++) {
			AsLcomm *l = &a->lcomm[j];
			AsSym *s = l->sym;
			uint64_t off = (bss->size + l->align - 1) & ~(l->align - 1);
			if (!s->defined || s->sec != bi || s->off != off)
				a->changed = 1;
			s->defined = 1;
			s->sec = bi;
			s->off = off;
			s->lastpass = a->pass;
			s->region = bss->region;
			s->size = l->size;
			s->sizeset = 1;
			if (s->type == OBJELF_STT_NOTYPE)
				s->type = OBJELF_STT_OBJECT;
			if (l->align > bss->align)
				bss->align = l->align;
			bss->size = off + l->size;
		}
	}
	for (k = 0; k < a->nsec; k++)
		if (!a->flushing)
			a->secs[k].rawsize = a->secs[k].size;
	for (k = 0; a->flushing && k < a->ntch; k++)
		a->secs[a->tch[k]].rawsize = a->secs[a->tch[k]].size;
	a->undefread = as_undefreads;
	/* (not when a chunk is flushed: a section may go on later) */
	if (a->final && a->arch->codepad && !a->flushing) {
		/* GAS rounds a code section up to its alignment: the
		 * `.balign N` that opens each of sigil's function sections
		 * pads the section end with NOPs (GAS turns the alignment
		 * into a whole-section pad, not just a start pad). */
		for (k = 0; k < a->nsec; k++) {
			AsSec *s = &a->secs[k];
			AsBuf pad = {0};
			uint64_t n;

			if (!a->arch->coderound
			|| !(s->flags & OBJELF_SHF_EXECINSTR) || s->align < 2)
				continue;
			n = (s->align - s->size % s->align) % s->align;
			if (!n)
				continue;
			a->arch->codepad(a, &pad, s->size, n);
			as_bytes(&s->data, pad.p, pad.n);
			s->size += pad.n;
			free(pad.p);
		}
	}
	free(scratch.p);
	return a->errors ? -1 : 0;
}

static int
sym_order(const void *x, const void *y)
{
	const AsSym *p = *(AsSym *const *)x, *q = *(AsSym *const *)y;

	if (p->phase != q->phase)
		return p->phase < q->phase ? -1 : 1;
	return p->seq < q->seq ? -1 : p->seq > q->seq;
}

static int
write_object(As *a)
{
	int i;
	size_t k;

	/* GAS puts the group sections first, one per signature */
	for (i = 0; i < a->nsec; i++) {
		AsSec *s = &a->secs[i];
		int j;
		s->groupid = OBJELF_INVALID;
		if (!s->group)
			continue;
		for (j = 0; j < i; j++)
			if (a->secs[j].group && !strcmp(a->secs[j].group, s->group))
				break;
		if (j < i) {
			if (a->secs[j].comdat != s->comdat)
				return as_err(a, "group '%s' mixes comdat and non-comdat",
					s->group);
			s->groupid = a->secs[j].groupid;
			continue;
		}
		s->groupid = objelf_add_section(a->obj, ".group",
			OBJELF_SHT_GROUP, 0, 4, 4);
		if (s->groupid == OBJELF_INVALID)
			return as_err(a, "cannot create group '%s'", s->group);
	}
	for (i = 0; i < a->nsec; i++) {
		AsSec *s = &a->secs[i];
		s->elfid = objelf_add_section(a->obj, s->name, s->type, s->flags,
			s->align, s->entsize);
		if (s->elfid == OBJELF_INVALID)
			return as_err(a, "cannot create section '%s'", s->name);
	}
	if (write_attributes(a))
		return -1;
	/* named symbols, in definition order: defined non-temporary
	 * symbols, globals, and commons; the order is the one a whole-file
	 * layout makes them in (phase, seq), with as_flush or not */
	qsort(a->syms, a->nsym, sizeof *a->syms, sym_order);
	for (k = 0; k < a->nsym; k++) {
		AsSym *s = a->syms[k];
		if (s->sec == AS_SEC_COMMON || (s->defined && !is_temp(s->name))
		|| (s->bind != OBJELF_STB_LOCAL && !s->defined))
			elfsym(a, s);
	}
	/* group signatures: an existing symbol, else a local one defined at
	 * the group section (as GAS does) */
	for (i = 0; i < a->nsec; i++) {
		AsSec *s = &a->secs[i];
		AsSym *sig;
		uint32_t id;
		int j;
		if (!s->group)
			continue;
		for (j = 0; j < i; j++)
			if (a->secs[j].group && !strcmp(a->secs[j].group, s->group))
				break;
		if (j == i) {
			sig = as_sym(a, s->group);
			if (sig->elfid != OBJELF_INVALID)
				id = sig->elfid;
			else if (sig->defined || sig->bind != OBJELF_STB_LOCAL)
				id = elfsym(a, sig);
			else
				id = sig->elfid = objelf_add_symbol(a->obj, sig->name,
					s->groupid, 0, 0, OBJELF_STB_LOCAL,
					OBJELF_STT_NOTYPE, 0);
			if (id == OBJELF_INVALID || objelf_set_group(a->obj,
				s->groupid, id, s->comdat ? OBJELF_GRP_COMDAT : 0))
				return as_err(a, "cannot create group '%s'", s->group);
		}
		if (objelf_add_group_member(a->obj, s->groupid, s->elfid))
			return as_err(a, "cannot add '%s' to group '%s'", s->name,
				s->group);
	}
	/* section bytes to objelf first: the fixups patch them in place
	 * (objelf's buffer, which does not move), and their relocations go
	 * straight to it */
	{
		size_t nf = 0;
		for (i = 0; i < a->nsec; i++)
			nf += a->secs[i].nfix;
		if (objelf_reserve_relocs(a->obj, nf))
			return as_err(a, "out of memory for relocations");
	}
	for (i = 0; i < a->nsec; i++) {
		AsSec *s = &a->secs[i];
		if (s->type == OBJELF_SHT_NOBITS) {
			if (objelf_set_size(a->obj, s->elfid, s->size))
				return as_err(a, "cannot size section '%s'", s->name);
		} else if (s->data.n) {
			if (objelf_append_take(a->obj, s->elfid, s->data.p,
				s->data.n, s->data.cap))
				return as_err(a, "cannot write section '%s'", s->name);
			s->data.p = objelf_section_data(a->obj, s->elfid);
			s->given = 1;
		}
	}
	/* fixups: relocations may add undefined symbols */
	for (i = 0; i < a->nsec; i++) {
		AsSec *s = &a->secs[i];
		for (k = 0; k < s->nfix; k++) {
			AsFix *f = &s->fix[k];
			int r;
			a->cursec = i;
			if (f->kind < 0)
				r = data_fixup(a, s, f);
			else
				r = a->arch->fixup(a, s, f);
			if (r) {
				fprintf(stderr, "%s:%d: sigil-as: (in fixup)\n",
					a->file, f->line);
				return -1;
			}
		}
		/* resolved (patched, or queued as relocations) */
		free(s->fix);
		s->fix = 0;
		s->nfix = s->cfix = 0;
	}
	if (as_dwarf_relocs(a))
		return -1;
	if (flush_relocs(a))
		return -1;
	return a->errors ? -1 : 0;
}

As *
as_open(const AsArch *arch, const char *file, ObjELF *obj)
{
	As *a = calloc(1, sizeof *a);

	if (!a) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	a->arch = arch;
	a->obj = obj;
	a->file = file ? file : "<sigil>";
	nnumlab = 0;
	add_sec(a, ".text", OBJELF_SHT_PROGBITS,
		OBJELF_SHF_ALLOC | OBJELF_SHF_EXECINSTR);
	add_sec(a, ".data", OBJELF_SHT_PROGBITS,
		OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE);
	add_sec(a, ".bss", OBJELF_SHT_NOBITS,
		OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE);
	return a;
}

int
as_text(As *a, const char *text, size_t len)
{
	return parse_text(a, text, len);
}

int
as_insn(As *a, const char *op, void *aux)
{
	AsStmt *st = newstmt(a, AS_INSN, a->pline);

	st->op = (char *)op;
	st->args = "";
	st->aux = aux;
	return 0;
}

int
as_raw(As *a, const void *bytes, size_t n)
{
	AsStmt *st;

	if (!n)
		return 0;
	st = newstmt(a, AS_RAW, a->pline);
	st->op = ".byte";
	st->args = "";
	st->raw = xrealloc(0, n);
	memcpy(st->raw, bytes, n);
	st->size = (uint32_t)n;
	return 0;
}

/* objelf has copies of what it needs: the rest goes before it writes
 * the file (its relocation and symbol sections are built then) */
static void
as_release(As *a)
{
	size_t i;
	int k;

	for (k = 0; k < a->nsec; k++) {
		free(a->secs[k].fix);
		if (!a->secs[k].given)
			free(a->secs[k].data.p);
		free(a->secs[k].name);
		free(a->secs[k].group);
	}
	free(a->secs);
	for (i = 0; i < a->nsym; i++) {
		free(a->syms[i]->name);
		free(a->syms[i]);
	}
	free(a->syms);
	free(a->htab);
	for (i = 0; i < a->memo_cap; i++)
		if (a->memo_k[i]) {
			free(a->memo_k[i]);
			free(a->memo_v[i]);
		}
	free(a->memo_k);
	free(a->memo_v);
	free(a->lcomm);
	free(a->tch);
	as_dwarf_free(a);
	free(a);
}

int
as_close(As *a)
{
	int i, r;

	if (a->errors)
		return -1;
	for (a->pass = 0; a->pass < MAXPASS; a->pass++) {
		if (run_pass(a))
			return -1;
		if (!a->changed && a->pass > 0)
			break;
	}
	if (a->pass == MAXPASS)
		return as_err(a, "layout did not converge");
	a->final = 1;
	if (run_pass(a))
		return -1;
	if (a->changed) {
		/* the final pass must reproduce the converged layout */
		return as_err(a, "final pass changed the layout");
	}
	for (i = 0; i < a->nsec; i++)
		if (a->secs[i].data.n != a->secs[i].size
		&& a->secs[i].type != OBJELF_SHT_NOBITS)
			return as_err(a, "section size mismatch");
	if (as_dwarf_build(a))
		return -1;
	if (a->arch->attributes)
		a->arch->attributes(a);
	if (a->arch->finish)
		a->arch->finish(a);
	/* the layout is final: the statements are not read again */
	for (i = 0; i < (int)a->nst; i++)
		free_stmt(&a->st[i]);
	free(a->st);
	a->st = 0;
	a->nst = a->cst = 0;
	/* fixups patch section bytes, so resolve them before the bytes are
	 * handed to objelf: write_object adds sections first only to get
	 * ELF indexes; it defers appending to after the fixups */
	r = write_object(a);
	as_release(a);
	return r;
}

int
as_assemble(const AsArch *arch, const char *text, size_t len,
	const char *file, ObjELF *obj)
{
	As *a = as_open(arch, file, obj);

	if (as_text(a, text, len))
		return -1;
	return as_close(a);
}

const AsArch *
as_arch_for(const char *t)
{
	if (!strcmp(t, "amd64_sysv"))
		return &as_amd64;
	if (!strcmp(t, "arm64"))
		return &as_arm64;
	if (!strcmp(t, "rv64"))
		return &as_rv64;
	if (!strcmp(t, "arm32"))
		return &as_arm32;
	return 0;
}
