#include "objelf.h"

#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

typedef struct ByteBuf ByteBuf;
typedef struct ObjSection ObjSection;
typedef struct ObjSymbol ObjSymbol;
typedef struct ObjReloc ObjReloc;
typedef struct OutSection OutSection;

struct ByteBuf {
	unsigned char *p;
	size_t n, cap;
};

struct ObjSection {
	char *name;
	uint32_t type;
	uint64_t flags, align, entsize, size;
	ByteBuf bytes;
	/* SHT_GROUP only */
	uint32_t sig, grpflags;
	uint32_t *members;
	size_t nmembers, cmembers;
};

struct ObjSymbol {
	char *name;
	uint32_t section;
	uint64_t value, size;
	uint8_t bind, type, other;
};

struct ObjReloc {
	uint32_t section;
	uint64_t offset;
	uint32_t symbol, type;
	int64_t addend;
};

struct ObjELF {
	ObjELFTarget target;
	ObjSection *sections;
	size_t nsection, csection;
	ObjSymbol *symbols;
	size_t nsymbol, csymbol;
	ObjReloc *relocs;
	size_t nreloc, creloc;
};

struct OutSection {
	const char *name;
	int owns_name;
	uint32_t nameoff;
	uint32_t type, link, info;
	uint64_t flags, offset, size, align, entsize;
	const unsigned char *data;
	ByteBuf owned;
};

static char *
copystr(const char *s)
{
	size_t n;
	char *p;

	if (!s)
		s = "";
	n = strlen(s) + 1;
	p = malloc(n);
	if (p)
		memcpy(p, s, n);
	return p;
}

static int
grow(void **p, size_t *cap, size_t need, size_t item)
{
	size_t n;
	void *q;

	if (need <= *cap)
		return 0;
	n = *cap ? *cap : 8;
	while (n < need) {
		if (n > SIZE_MAX / 2) {
			errno = ENOMEM;
			return -1;
		}
		n *= 2;
	}
	if (item && n > SIZE_MAX / item) {
		errno = ENOMEM;
		return -1;
	}
	q = realloc(*p, n * item);
	if (!q) {
		errno = ENOMEM;
		return -1;
	}
	*p = q;
	*cap = n;
	return 0;
}

static int
buf_reserve(ByteBuf *b, size_t add)
{
	size_t need, cap;
	unsigned char *p;

	if (add > SIZE_MAX - b->n) {
		errno = EOVERFLOW;
		return -1;
	}
	need = b->n + add;
	if (need <= b->cap)
		return 0;
	cap = b->cap ? b->cap : 128;
	while (cap < need) {
		if (cap > SIZE_MAX / 2) {
			cap = need;
			break;
		}
		cap *= 2;
	}
	p = realloc(b->p, cap);
	if (!p) {
		errno = ENOMEM;
		return -1;
	}
	b->p = p;
	b->cap = cap;
	return 0;
}

static int
buf_bytes(ByteBuf *b, const void *p, size_t n)
{
	if (buf_reserve(b, n) != 0)
		return -1;
	if (n)
		memcpy(b->p + b->n, p, n);
	b->n += n;
	return 0;
}

static int
buf_zero(ByteBuf *b, size_t n)
{
	if (buf_reserve(b, n) != 0)
		return -1;
	memset(b->p + b->n, 0, n);
	b->n += n;
	return 0;
}

static int
power2(uint64_t n)
{
	return n == 0 || (n & (n - 1)) == 0;
}

static int
buf_u8(ByteBuf *b, uint8_t x)
{
	return buf_bytes(b, &x, 1);
}

static int
buf_u16(ByteBuf *b, uint16_t x)
{
	unsigned char p[2] = {(unsigned char)x, (unsigned char)(x >> 8)};
	return buf_bytes(b, p, sizeof p);
}

static int
buf_u32(ByteBuf *b, uint32_t x)
{
	unsigned char p[4] = {
		(unsigned char)x, (unsigned char)(x >> 8),
		(unsigned char)(x >> 16), (unsigned char)(x >> 24)
	};
	return buf_bytes(b, p, sizeof p);
}

static int
buf_u64(ByteBuf *b, uint64_t x)
{
	unsigned char p[8] = {
		(unsigned char)x, (unsigned char)(x >> 8),
		(unsigned char)(x >> 16), (unsigned char)(x >> 24),
		(unsigned char)(x >> 32), (unsigned char)(x >> 40),
		(unsigned char)(x >> 48), (unsigned char)(x >> 56)
	};
	return buf_bytes(b, p, sizeof p);
}

static void
patch_u16(ByteBuf *b, size_t off, uint16_t x)
{
	b->p[off] = (unsigned char)x;
	b->p[off + 1] = (unsigned char)(x >> 8);
}

static void
patch_u32(ByteBuf *b, size_t off, uint32_t x)
{
	b->p[off] = (unsigned char)x;
	b->p[off + 1] = (unsigned char)(x >> 8);
	b->p[off + 2] = (unsigned char)(x >> 16);
	b->p[off + 3] = (unsigned char)(x >> 24);
}

static void
patch_u64(ByteBuf *b, size_t off, uint64_t x)
{
	patch_u32(b, off, (uint32_t)x);
	patch_u32(b, off + 4, (uint32_t)(x >> 32));
}

/* Appends a NUL-terminated string and returns its offset in the table. */
static uint32_t
str_add(ByteBuf *b, const char *s)
{
	uint32_t off;

	if (!s)
		s = "";
	if (b->n > UINT32_MAX)
		return OBJELF_INVALID;
	off = (uint32_t)b->n;
	if (buf_bytes(b, s, strlen(s) + 1) != 0)
		return OBJELF_INVALID;
	return off;
}

static int
valid_target(ObjELFTarget t)
{
	return (t.elf_class == OBJELF_CLASS32 || t.elf_class == OBJELF_CLASS64)
		&& t.data == OBJELF_DATA_LSB && t.machine != 0
		&& (t.rela == 0 || t.rela == 1);
}

ObjELFTarget
objelf_target_amd64(void)
{
	return (ObjELFTarget){OBJELF_CLASS64, OBJELF_DATA_LSB, 62, 0, 1};
}

ObjELFTarget
objelf_target_arm64(void)
{
	return (ObjELFTarget){OBJELF_CLASS64, OBJELF_DATA_LSB, 183, 0, 1};
}

ObjELFTarget
objelf_target_arm32(void)
{
	/* EABI version 5. This backend is integer-only, so leave the float ABI
	 * unspecified just as GNU as does for ARM-state integer assembly. */
	return (ObjELFTarget){OBJELF_CLASS32, OBJELF_DATA_LSB, 40, 0x05000000, 0};
}

ObjELFTarget
objelf_target_rv64(void)
{
	/* EF_RISCV_FLOAT_ABI_DOUBLE. */
	return (ObjELFTarget){OBJELF_CLASS64, OBJELF_DATA_LSB, 243, 4, 1};
}

ObjELF *
objelf_create(ObjELFTarget target)
{
	ObjELF *o;

	if (!valid_target(target)) {
		errno = EINVAL;
		return NULL;
	}
	o = calloc(1, sizeof *o);
	if (!o) {
		errno = ENOMEM;
		return NULL;
	}
	o->target = target;
	return o;
}

void
objelf_set_flags(ObjELF *o, uint32_t flags)
{
	if (o)
		o->target.flags = flags;
}

void
objelf_destroy(ObjELF *o)
{
	size_t i;

	if (!o)
		return;
	for (i = 0; i < o->nsection; i++) {
		free(o->sections[i].name);
		free(o->sections[i].bytes.p);
		free(o->sections[i].members);
	}
	for (i = 0; i < o->nsymbol; i++)
		free(o->symbols[i].name);
	free(o->sections);
	free(o->symbols);
	free(o->relocs);
	free(o);
}

uint32_t
objelf_add_section(ObjELF *o, const char *name, uint32_t type,
	uint64_t flags, uint64_t align, uint64_t entsize)
{
	ObjSection *s;
	size_t i;

	if (!o || !name || !*name || type == OBJELF_SHT_NULL
		|| type == OBJELF_SHT_SYMTAB || type == OBJELF_SHT_STRTAB
		|| type == OBJELF_SHT_RELA || type == OBJELF_SHT_REL
		|| !power2(align)) {
		errno = EINVAL;
		return OBJELF_INVALID;
	}
	/* group members (and the groups themselves) may share a name */
	for (i = 0; i < o->nsection && type != OBJELF_SHT_GROUP
		&& !(flags & OBJELF_SHF_GROUP); i++)
		if (!(o->sections[i].flags & OBJELF_SHF_GROUP)
			&& strcmp(o->sections[i].name, name) == 0) {
			errno = EEXIST;
			return OBJELF_INVALID;
		}
	if (o->nsection >= UINT16_MAX - 4) {
		errno = EOVERFLOW;
		return OBJELF_INVALID;
	}
	if (grow((void **)&o->sections, &o->csection, o->nsection + 1,
		sizeof o->sections[0]) != 0)
		return OBJELF_INVALID;
	s = &o->sections[o->nsection];
	memset(s, 0, sizeof *s);
	s->name = copystr(name);
	if (!s->name) {
		errno = ENOMEM;
		return OBJELF_INVALID;
	}
	s->type = type;
	s->flags = flags;
	s->align = align ? align : 1;
	s->entsize = entsize;
	s->sig = OBJELF_INVALID;
	return (uint32_t)++o->nsection;
}

int
objelf_set_group(ObjELF *o, uint32_t group, uint32_t sig, uint32_t grpflags)
{
	if (!o || group == 0 || group > o->nsection
		|| o->sections[group - 1].type != OBJELF_SHT_GROUP
		|| sig >= o->nsymbol) {
		errno = EINVAL;
		return -1;
	}
	o->sections[group - 1].sig = sig;
	o->sections[group - 1].grpflags = grpflags;
	return 0;
}

int
objelf_add_group_member(ObjELF *o, uint32_t group, uint32_t member)
{
	ObjSection *g;

	if (!o || group == 0 || group > o->nsection || member == 0
		|| member > o->nsection
		|| o->sections[group - 1].type != OBJELF_SHT_GROUP
		|| !(o->sections[member - 1].flags & OBJELF_SHF_GROUP)) {
		errno = EINVAL;
		return -1;
	}
	g = &o->sections[group - 1];
	if (grow((void **)&g->members, &g->cmembers, g->nmembers + 1,
		sizeof g->members[0]) != 0)
		return -1;
	g->members[g->nmembers++] = member;
	return 0;
}

int
objelf_append(ObjELF *o, uint32_t section, const void *data, size_t n)
{
	ObjSection *s;

	if (!o || section == 0 || section > o->nsection || (!data && n)) {
		errno = EINVAL;
		return -1;
	}
	s = &o->sections[section - 1];
	if (s->type == OBJELF_SHT_NOBITS || n > UINT64_MAX - s->size) {
		errno = EINVAL;
		return -1;
	}
	if (buf_bytes(&s->bytes, data, n) != 0)
		return -1;
	s->size = s->bytes.n;
	return 0;
}

/* objelf_append, taking over p (malloc'd, cap bytes) when the section is
 * still empty instead of copying it; else it is copied and freed */
int
objelf_append_take(ObjELF *o, uint32_t section, void *p, size_t n, size_t cap)
{
	ObjSection *s;

	if (o && section && section <= o->nsection) {
		s = &o->sections[section - 1];
		if (s->type != OBJELF_SHT_NOBITS && !s->bytes.p && !s->bytes.n) {
			s->bytes.p = p;
			s->bytes.n = n;
			s->bytes.cap = cap;
			s->size = n;
			return 0;
		}
	}
	{
		int r = objelf_append(o, section, p, n);
		free(p);
		return r;
	}
}

int
objelf_set_size(ObjELF *o, uint32_t section, uint64_t size)
{
	ObjSection *s;

	if (!o || section == 0 || section > o->nsection) {
		errno = EINVAL;
		return -1;
	}
	s = &o->sections[section - 1];
	if (s->type != OBJELF_SHT_NOBITS) {
		errno = EINVAL;
		return -1;
	}
	s->size = size;
	return 0;
}

uint32_t
objelf_add_symbol(ObjELF *o, const char *name, uint32_t section,
	uint64_t value, uint64_t size, uint8_t bind, uint8_t type, uint8_t other)
{
	ObjSymbol *s;

	if (!o || bind > OBJELF_STB_WEAK || type > 15
		|| (section != OBJELF_SHN_UNDEF && section != OBJELF_SHN_ABS && section != OBJELF_SHN_COMMON
			&& (section == 0 || section > o->nsection))) {
		errno = EINVAL;
		return OBJELF_INVALID;
	}
	if (o->nsymbol >= UINT32_MAX - 1) {
		errno = EOVERFLOW;
		return OBJELF_INVALID;
	}
	if (grow((void **)&o->symbols, &o->csymbol, o->nsymbol + 1,
		sizeof o->symbols[0]) != 0)
		return OBJELF_INVALID;
	s = &o->symbols[o->nsymbol];
	memset(s, 0, sizeof *s);
	s->name = copystr(name);
	if (!s->name) {
		errno = ENOMEM;
		return OBJELF_INVALID;
	}
	s->section = section;
	s->value = value;
	s->size = size;
	s->bind = bind;
	s->type = type;
	s->other = other;
	return (uint32_t)o->nsymbol++;
}

uint32_t
objelf_find_symbol(ObjELF *o, const char *name)
{
	size_t i;

	if (!o || !name)
		return OBJELF_INVALID;
	for (i = 0; i < o->nsymbol; i++)
		if (strcmp(o->symbols[i].name, name) == 0)
			return (uint32_t)i;
	return OBJELF_INVALID;
}

uint32_t
objelf_define_symbol(ObjELF *o, const char *name, uint32_t section,
	uint64_t value, uint64_t size, uint8_t bind, uint8_t type, uint8_t other)
{
	uint32_t id = objelf_find_symbol(o, name);
	ObjSymbol *s;

	if (id == OBJELF_INVALID)
		return objelf_add_symbol(o, name, section, value, size,
			bind, type, other);
	s = &o->symbols[id];
	if (s->section != OBJELF_SHN_UNDEF || section == OBJELF_SHN_UNDEF) {
		errno = EEXIST;
		return OBJELF_INVALID;
	}
	s->section = section;
	s->value = value;
	s->size = size;
	s->bind = bind;
	s->type = type;
	s->other = other;
	return id;
}

/* a section's bytes as objelf holds them (they do not move unless more
 * are appended), or 0 */
unsigned char *
objelf_section_data(ObjELF *o, uint32_t section)
{
	if (!o || section == 0 || section > o->nsection)
		return 0;
	return o->sections[section - 1].bytes.p;
}

/* room for n more relocations, exactly (not doubled) */
int
objelf_reserve_relocs(ObjELF *o, size_t n)
{
	ObjReloc *p;

	if (!o || o->nreloc + n <= o->creloc)
		return 0;
	p = realloc(o->relocs, (o->nreloc + n) * sizeof *p);
	if (!p) {
		errno = ENOMEM;
		return -1;
	}
	o->relocs = p;
	o->creloc = o->nreloc + n;
	return 0;
}

int
objelf_add_reloc(ObjELF *o, uint32_t section, uint64_t offset,
	uint32_t symbol, uint32_t type, int64_t addend)
{
	ObjSection *s;

	if (!o || section == 0 || section > o->nsection
		|| (symbol != OBJELF_INVALID && symbol >= o->nsymbol) || type == 0
		|| (!o->target.rela && addend != 0)) {
		errno = EINVAL;
		return -1;
	}
	s = &o->sections[section - 1];
	if (offset >= s->size) {
		errno = EINVAL;
		return -1;
	}
	if (grow((void **)&o->relocs, &o->creloc, o->nreloc + 1,
		sizeof o->relocs[0]) != 0)
		return -1;
	o->relocs[o->nreloc++] = (ObjReloc){section, offset, symbol, type, addend};
	return 0;
}

static void
out_sections_free(OutSection *s, size_t n)
{
	size_t i;

	if (!s)
		return;
	for (i = 0; i < n; i++) {
		free(s[i].owned.p);
		if (s[i].owns_name)
			free((char *)s[i].name);
	}
	free(s);
}

static int
emit_symbol(ByteBuf *b, int is64, uint32_t name, uint8_t bind,
	uint8_t type, uint8_t other, uint32_t shndx, uint64_t value, uint64_t size)
{
	uint8_t info = (uint8_t)((bind << 4) | (type & 15));

	if (is64) {
		return buf_u32(b, name) || buf_u8(b, info) || buf_u8(b, other)
			|| buf_u16(b, (uint16_t)shndx) || buf_u64(b, value)
			|| buf_u64(b, size) ? -1 : 0;
	}
	if (value > UINT32_MAX || size > UINT32_MAX) {
		errno = EOVERFLOW;
		return -1;
	}
	return buf_u32(b, name) || buf_u32(b, (uint32_t)value)
		|| buf_u32(b, (uint32_t)size) || buf_u8(b, info)
		|| buf_u8(b, other) || buf_u16(b, (uint16_t)shndx) ? -1 : 0;
}

static int
emit_reloc(ByteBuf *b, int is64, int rela, uint64_t offset,
	uint32_t sym, uint32_t type, int64_t addend)
{
	if (is64) {
		if (buf_u64(b, offset) != 0
			|| buf_u64(b, ((uint64_t)sym << 32) | type) != 0)
			return -1;
		return rela ? buf_u64(b, (uint64_t)addend) : 0;
	}
	if (offset > UINT32_MAX || sym > 0x00ffffffu || type > 0xffu) {
		errno = EOVERFLOW;
		return -1;
	}
	if (buf_u32(b, (uint32_t)offset) != 0
		|| buf_u32(b, (sym << 8) | type) != 0)
		return -1;
	if (rela) {
		if (addend < INT32_MIN || addend > INT32_MAX) {
			errno = EOVERFLOW;
			return -1;
		}
		return buf_u32(b, (uint32_t)addend);
	}
	return 0;
}

static int
emit_shdr(ByteBuf *b, int is64, OutSection *s)
{
	if (is64) {
		return buf_u32(b, s->nameoff) || buf_u32(b, s->type)
			|| buf_u64(b, s->flags) || buf_u64(b, 0)
			|| buf_u64(b, s->offset) || buf_u64(b, s->size)
			|| buf_u32(b, s->link) || buf_u32(b, s->info)
			|| buf_u64(b, s->align) || buf_u64(b, s->entsize) ? -1 : 0;
	}
	if (s->flags > UINT32_MAX || s->offset > UINT32_MAX
		|| s->size > UINT32_MAX || s->align > UINT32_MAX
		|| s->entsize > UINT32_MAX) {
		errno = EOVERFLOW;
		return -1;
	}
	return buf_u32(b, s->nameoff) || buf_u32(b, s->type)
		|| buf_u32(b, (uint32_t)s->flags) || buf_u32(b, 0)
		|| buf_u32(b, (uint32_t)s->offset) || buf_u32(b, (uint32_t)s->size)
		|| buf_u32(b, s->link) || buf_u32(b, s->info)
		|| buf_u32(b, (uint32_t)s->align) || buf_u32(b, (uint32_t)s->entsize)
		? -1 : 0;
}

static int
write_header(ByteBuf *b, int is64, ObjELFTarget t, uint64_t shoff,
	uint16_t shnum, uint16_t shstrndx)
{
	if (b->n < (is64 ? 64u : 52u)) {
		errno = EINVAL;
		return -1;
	}
	memcpy(b->p, "\177ELF", 4);
	b->p[4] = t.elf_class;
	b->p[5] = t.data;
	b->p[6] = 1; /* EV_CURRENT */
	b->p[7] = 0; /* ELFOSABI_SYSV */
	b->p[8] = 0;
	if (is64) {
		patch_u16(b, 16, 1); /* ET_REL */
		patch_u16(b, 18, t.machine);
		patch_u32(b, 20, 1);
		patch_u64(b, 24, 0); /* entry */
		patch_u64(b, 32, 0); /* program headers */
		patch_u64(b, 40, shoff);
		patch_u32(b, 48, t.flags);
		patch_u16(b, 52, 64);
		patch_u16(b, 54, 0);
		patch_u16(b, 56, 0);
		patch_u16(b, 58, 64);
		patch_u16(b, 60, shnum);
		patch_u16(b, 62, shstrndx);
	} else {
		if (shoff > UINT32_MAX) {
			errno = EOVERFLOW;
			return -1;
		}
		patch_u16(b, 16, 1); /* ET_REL */
		patch_u16(b, 18, t.machine);
		patch_u32(b, 20, 1);
		patch_u32(b, 24, 0); /* entry */
		patch_u32(b, 28, 0); /* program headers */
		patch_u32(b, 32, (uint32_t)shoff);
		patch_u32(b, 36, t.flags);
		patch_u16(b, 40, 52);
		patch_u16(b, 42, 0);
		patch_u16(b, 44, 0);
		patch_u16(b, 46, 40);
		patch_u16(b, 48, shnum);
		patch_u16(b, 50, shstrndx);
	}
	return 0;
}

int
objelf_write(ObjELF *o, FILE *f)
{
	ByteBuf file = {0}, strtab = {0}, shstrtab = {0}, symtab = {0};
	OutSection *s = NULL;
	uint32_t *symmap = NULL, *relmap = NULL;
	size_t nrelsec = 0, nout = 0, i, j, k;
	size_t symtab_i, strtab_i, shstrtab_i;
	size_t nlocal = 0, nglobal = 0, nsecsym = 0, symcount;
	int is64, rela;
	uint64_t shoff;
	int rc = -1;

	if (!o || !f || !valid_target(o->target)) {
		errno = EINVAL;
		return -1;
	}
	is64 = o->target.elf_class == OBJELF_CLASS64;
	rela = o->target.rela;
	for (i = 0; i < o->nsection; i++) {
		for (j = 0; j < o->nreloc; j++)
			if (o->relocs[j].section == i + 1)
				break;
		if (j < o->nreloc)
			nrelsec++;
	}
	nout = o->nsection + nrelsec + 3; /* relocation sections, symtab, strtab, shstrtab */
	if (nout + 1 > UINT16_MAX || nout + 1 > SIZE_MAX / sizeof *s) {
		errno = EOVERFLOW;
		goto done;
	}
	s = calloc(nout + 1, sizeof *s); /* index zero is the null section */
	relmap = malloc((o->nsection + 1) * sizeof *relmap);
	symmap = malloc((o->nsymbol ? o->nsymbol : 1) * sizeof *symmap);
	if (!s || !relmap || !symmap) {
		errno = ENOMEM;
		goto done;
	}
	for (i = 0; i <= o->nsection; i++)
		relmap[i] = OBJELF_INVALID;

	/* User sections keep their order and their one-based ELF section IDs. */
	for (i = 0; i < o->nsection; i++) {
		ObjSection *in = &o->sections[i];
		OutSection *out = &s[i + 1];
		out->name = in->name;
		out->type = in->type;
		out->flags = in->flags;
		out->size = in->size;
		out->align = in->align;
		out->entsize = in->entsize;
		if (in->type != OBJELF_SHT_NOBITS) {
			if (in->bytes.n != in->size) {
				errno = EINVAL;
				goto done;
			}
			out->data = in->bytes.p;  /* borrowed: o outlives the write */
			out->size = in->bytes.n;
		}
	}

	/* One REL/RELA section for every user section with relocations. */
	k = o->nsection + 1;
	for (i = 1; i <= o->nsection; i++) {
		size_t nr = 0;
		for (j = 0; j < o->nreloc; j++)
			if (o->relocs[j].section == i)
				nr++;
		if (!nr)
			continue;
		{
			const char *prefix = rela ? ".rela" : ".rel";
			size_t n = strlen(prefix) + strlen(s[i].name) + 1;
			char *name = malloc(n);
			if (!name) {
				errno = ENOMEM;
				goto done;
			}
			snprintf(name, n, "%s%s", prefix, s[i].name);
			s[k].name = name;
		s[k].owns_name = 1;
		}
		s[k].type = rela ? OBJELF_SHT_RELA : OBJELF_SHT_REL;
		s[k].flags = OBJELF_SHF_INFO_LINK
			| (s[i].flags & OBJELF_SHF_GROUP);
		s[k].align = is64 ? 8 : 4;
		s[k].entsize = is64 ? (rela ? 24 : 16) : (rela ? 12 : 8);
		s[k].info = (uint32_t)i;
		relmap[i] = (uint32_t)k;
		k++;
	}

	symtab_i = k++;
	strtab_i = k++;
	shstrtab_i = k++;
	if (k != nout + 1) {
		errno = EINVAL;
		goto done;
	}
	s[symtab_i].name = ".symtab";
	s[symtab_i].type = OBJELF_SHT_SYMTAB;
	s[symtab_i].align = is64 ? 8 : 4;
	s[symtab_i].entsize = is64 ? 24 : 16;
	s[symtab_i].link = (uint32_t)strtab_i;
	s[strtab_i].name = ".strtab";
	s[strtab_i].type = OBJELF_SHT_STRTAB;
	s[strtab_i].align = 1;
	s[shstrtab_i].name = ".shstrtab";
	s[shstrtab_i].type = OBJELF_SHT_STRTAB;
	s[shstrtab_i].align = 1;

	/* Count and number symbols: null, section symbols, locals, then globals. */
	for (i = 0; i < o->nsymbol; i++) {
		if (o->symbols[i].bind == OBJELF_STB_LOCAL)
			nlocal++;
		else
			nglobal++;
	}
	for (i = 0; i < o->nsection; i++)
		if (o->sections[i].type != OBJELF_SHT_GROUP)
			nsecsym++;
	symcount = 1 + nsecsym + nlocal + nglobal;
	if (symcount > UINT32_MAX || symcount > SIZE_MAX / sizeof *symmap) {
		errno = EOVERFLOW;
		goto done;
	}
	if (buf_zero(&symtab, is64 ? 24 : 16) != 0
		|| buf_zero(&strtab, 1) != 0)
		goto done;

	/* Section symbols are local and precede all named symbols. */
	for (i = 0; i < o->nsection; i++)
		if (o->sections[i].type != OBJELF_SHT_GROUP
			&& emit_symbol(&symtab, is64, 0, OBJELF_STB_LOCAL, 3, 0,
			(uint32_t)i + 1, 0, 0) != 0)
			goto done;

	/* Named local symbols. */
	j = 1 + nsecsym;
	for (i = 0; i < o->nsymbol; i++) {
		ObjSymbol *in = &o->symbols[i];
		uint32_t nameoff;
		if (in->bind != OBJELF_STB_LOCAL)
			continue;
		nameoff = str_add(&strtab, in->name);
		if (nameoff == OBJELF_INVALID
			|| emit_symbol(&symtab, is64, nameoff, in->bind, in->type,
				in->other, in->section, in->value, in->size) != 0)
			goto done;
		symmap[i] = (uint32_t)j++;
	}
	/* Named global and weak symbols. */
	for (i = 0; i < o->nsymbol; i++) {
		ObjSymbol *in = &o->symbols[i];
		uint32_t nameoff;
		if (in->bind == OBJELF_STB_LOCAL)
			continue;
		nameoff = str_add(&strtab, in->name);
		if (nameoff == OBJELF_INVALID
			|| emit_symbol(&symtab, is64, nameoff, in->bind, in->type,
				in->other, in->section, in->value, in->size) != 0)
			goto done;
		symmap[i] = (uint32_t)j++;
	}
	if (j != symcount || buf_bytes(&s[symtab_i].owned, symtab.p, symtab.n) != 0)
		goto done;
	s[symtab_i].data = s[symtab_i].owned.p;
	s[symtab_i].size = symtab.n;
	s[symtab_i].info = (uint32_t)(1 + nsecsym + nlocal);

	/* Group bodies: flags, then each member and its relocation section. */
	for (i = 0; i < o->nsection; i++) {
		ObjSection *in = &o->sections[i];
		OutSection *out = &s[i + 1];
		ByteBuf *b = &out->owned;
		if (in->type != OBJELF_SHT_GROUP)
			continue;
		if (in->sig == OBJELF_INVALID) {
			errno = EINVAL;
			goto done;
		}
		b->n = 0;
		if (buf_u32(b, in->grpflags) != 0)
			goto done;
		for (k = 0; k < in->nmembers; k++) {
			uint32_t m = in->members[k];
			if (buf_u32(b, m) != 0
				|| (relmap[m] != OBJELF_INVALID
					&& buf_u32(b, relmap[m]) != 0))
				goto done;
		}
		out->data = b->p;
		out->size = b->n;
		out->link = (uint32_t)symtab_i;
		out->info = symmap[in->sig];
	}
	if (buf_bytes(&s[strtab_i].owned, strtab.p, strtab.n) != 0)
		goto done;
	s[strtab_i].data = s[strtab_i].owned.p;
	s[strtab_i].size = strtab.n;

	/* Relocations use the final, local-first symbol indexes. */
	for (i = 0; i < o->nreloc; i++) {
		ObjReloc *r = &o->relocs[i];
		uint32_t ri = relmap[r->section];
		uint32_t symi = r->symbol == OBJELF_INVALID ? 0
			: symmap[r->symbol];
		if (ri == OBJELF_INVALID
			|| emit_reloc(&s[ri].owned, is64, rela, r->offset,
				symi, r->type, r->addend) != 0)
			goto done;
	}
	for (i = o->nsection + 1; i < symtab_i; i++) {
		s[i].data = s[i].owned.p;
		s[i].size = s[i].owned.n;
		s[i].link = (uint32_t)symtab_i;
	}

	/* Build .shstrtab after every output section has its final name. */
	if (buf_zero(&shstrtab, 1) != 0)
		goto done;
	for (i = 1; i <= nout; i++) {
		s[i].nameoff = str_add(&shstrtab, s[i].name);
		if (s[i].nameoff == OBJELF_INVALID)
			goto done;
	}
	if (buf_bytes(&s[shstrtab_i].owned, shstrtab.p, shstrtab.n) != 0)
		goto done;
	s[shstrtab_i].data = s[shstrtab_i].owned.p;
	s[shstrtab_i].size = shstrtab.n;

	/* Lay out section payloads, then the section-header table: the
	 * offsets first, then the file is written piece by piece (the
	 * payloads are not copied into one image) */
	{
		uint64_t at = is64 ? 64 : 52, a2;
		static const unsigned char zeros[64];

		for (i = 1; i <= nout; i++) {
			OutSection *out = &s[i];
			a2 = out->align ? out->align : 1;
			if (!power2(a2)) {
				errno = EINVAL;
				goto done;
			}
			at = (at + a2 - 1) & ~(a2 - 1);
			out->offset = at;
			if (out->type != OBJELF_SHT_NOBITS)
				at += out->size;
		}
		a2 = is64 ? 8 : 4;
		shoff = (at + a2 - 1) & ~(a2 - 1);
		if (buf_zero(&file, is64 ? 64 : 52) != 0
		|| write_header(&file, is64, o->target, shoff,
			(uint16_t)(nout + 1), (uint16_t)shstrtab_i) != 0)
			goto done;
		if (fwrite(file.p, 1, file.n, f) != file.n)
			goto ioerr;
		at = file.n;
		for (i = 1; i <= nout; i++) {
			OutSection *out = &s[i];
			while (at < out->offset) {
				size_t z = out->offset - at > sizeof zeros
					? sizeof zeros : (size_t)(out->offset - at);
				if (fwrite(zeros, 1, z, f) != z)
					goto ioerr;
				at += z;
			}
			if (out->type != OBJELF_SHT_NOBITS && out->size) {
				if (fwrite(out->data, 1, (size_t)out->size, f) != out->size)
					goto ioerr;
				at += out->size;
			}
		}
		while (at < shoff) {
			if (fputc(0, f) == EOF)
				goto ioerr;
			at++;
		}
		file.n = 0;
		if (emit_shdr(&file, is64, &(OutSection){0}) != 0)
			goto done; /* section zero */
		for (i = 1; i <= nout; i++)
			if (emit_shdr(&file, is64, &s[i]) != 0)
				goto done;
		if (fwrite(file.p, 1, file.n, f) != file.n || fflush(f) != 0)
			goto ioerr;
	}
	rc = 0;
	goto done;
ioerr:
	if (!errno)
		errno = EIO;

done:
	free(file.p);
	free(strtab.p);
	free(shstrtab.p);
	free(symtab.p);
	free(symmap);
	free(relmap);
	out_sections_free(s, nout + 1);
	return rc;
}
