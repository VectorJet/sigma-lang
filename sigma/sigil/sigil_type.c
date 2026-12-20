#include "sigil.h"
#include <string.h>

SigilType sigil_prim_void = { STY_VOID, 0, 0, K0, -1 };
/* char is a 32-bit Unicode scalar — identical to u32 in the IR (Kw),
 * distinct only for type checking (book 29.1.1). */
SigilType sigil_prim_char = { STY_CHAR, 4, 4, Kw, -1 };
SigilType sigil_prim_f32  = { STY_F32,  4, 4, Ks, -1 };
SigilType sigil_prim_f64  = { STY_F64,  8, 8, Kd, -1 };
/* no class: an f128 is never a value, only the field of an aggregate,
 * which the ABIs pass in one SIMD register (arm64) or two GPRs (rv64) */
SigilType sigil_prim_f128 = { STY_F128, 16, 16, K0, -1 };

typedef struct NamedType NamedType;
struct NamedType {
	char *name;
	SigilType *type;
	NamedType *hnext;
};

/* Interned int<N, s> types (book 29.1.1): one SigilType per (bits, sign)
 * pair, so type equality is pointer equality on the canonical form and
 * i8 is literally the same type as int<8, 1>. */
typedef struct IntType IntType;
struct IntType {
	SigilType ty;
	IntType *next;
};

static char *
sigil_strdup(const char *s)
{
	if (!s) return NULL;
	size_t len = strlen(s);
	char *d = emalloc(len + 1);
	memcpy(d, s, len + 1);
	return d;
}

/* Layout of int<N, s> (book 2.2.5.5, 29.14 steps 1-2):
 *   N <= 64: ceil(N/8) bytes, packed: aligned to the largest power of two
 *            dividing the size (an i24 is 3 bytes, aligned 1; an i48 is 6,
 *            aligned 2), in the w (N <= 32) or l register class. The
 *            parser loads and stores 3/5/6/7-byte values in pieces;
 *   N > 64:  ceil(N/64) little-endian 64-bit limbs, 16-byte aligned up to
 *            128 bits and 8-byte (limb) aligned beyond. They live in
 *            memory; a temp of the type holds their address (l class).
 * The size is always a multiple of the alignment, so arrays of any width
 * stride correctly. */
static void
int_layout(SigilType *t, uint bits, int sign)
{
	memset(t, 0, sizeof *t);
	t->kind = STY_INT;
	t->qbe_ty = -1;
	t->u.integer.bits = bits;
	t->u.integer.sign = sign != 0;
	if (bits <= 64) {
		t->size = (bits + 7) / 8;
		t->align = (t->size & 1) ? 1 : (t->size & 2) ? 2 : (t->size & 4) ? 4 : 8;
		t->qbe_cls = bits <= 32 ? Kw : Kl;
	} else {
		/* a temp of this type holds the address of its limbs */
		t->size = (uint64_t)((bits + 63) / 64) * 8;
		t->align = bits <= 128 ? 16 : 8;
		t->qbe_cls = PCLS;
	}
}

SigilType *
sigil_type_int_new(uint bits, int sign)
{
	SigilType *t = emalloc(sizeof *t);

	int_layout(t, bits, sign);
	return t;
}

SigilType *
sigil_type_int(SigilTypes *ts, uint bits, int sign)
{
	IntType *it;

	sign = sign != 0;
	for (it = ts->ints; it; it = it->next)
		if (it->ty.u.integer.bits == bits && it->ty.u.integer.sign == sign)
			return &it->ty;
	it = emalloc(sizeof *it);
	int_layout(&it->ty, bits, sign);
	it->next = ts->ints;
	ts->ints = it;
	return &it->ty;
}

void
sigil_init_types(SigilTypes *ts)
{
	memset(ts->named, 0, sizeof ts->named);
	ts->i1   = sigil_type_int(ts, 1, 0);
	ts->i8   = sigil_type_int(ts, 8, 1);
	ts->u8   = sigil_type_int(ts, 8, 0);
	ts->i16  = sigil_type_int(ts, 16, 1);
	ts->u16  = sigil_type_int(ts, 16, 0);
	ts->i32  = sigil_type_int(ts, 32, 1);
	ts->u32  = sigil_type_int(ts, 32, 0);
	ts->i64  = sigil_type_int(ts, 64, 1);
	ts->u64  = sigil_type_int(ts, 64, 0);
	ts->i128 = sigil_type_int(ts, 128, 1);
	ts->u128 = sigil_type_int(ts, 128, 0);
}

SigilType *
sigil_unalias(SigilType *t)
{
	while (t && t->kind == STY_ALIAS)
		t = t->u.alias.target;
	return t;
}

/* sigIL aliases are transparent, while every concrete type constructor is
 * structural. In particular, integer signedness, char-vs-u32, aggregate
 * layout, and nested pointer element types all participate in equality. */
int
sigil_type_equal(SigilType *a, SigilType *b)
{
	uint i;

	a = sigil_unalias(a);
	b = sigil_unalias(b);
	if (a == b)
		return 1;
	if (!a || !b || a->kind != b->kind)
		return 0;
	switch (a->kind) {
	case STY_VOID: case STY_CHAR: case STY_F32: case STY_F64: case STY_F128:
		return 1;
	case STY_INT:
		return a->u.integer.bits == b->u.integer.bits
			&& a->u.integer.sign == b->u.integer.sign;
	case STY_PTR:
		if (!a->u.ptr_elem || !b->u.ptr_elem)
			return a->u.ptr_elem == b->u.ptr_elem;
		return sigil_type_equal(a->u.ptr_elem, b->u.ptr_elem);
	case STY_ARRAY:
		return a->u.array.count == b->u.array.count
			&& sigil_type_equal(a->u.array.elem, b->u.array.elem);
	case STY_STRUCT: case STY_UNION:
		if (a->size != b->size || a->align != b->align
		|| a->u.structure.nfields != b->u.structure.nfields)
			return 0;
		for (i = 0; i < a->u.structure.nfields; i++)
			if (a->u.structure.offsets[i] != b->u.structure.offsets[i]
			|| !sigil_type_equal(a->u.structure.fields[i],
				b->u.structure.fields[i]))
				return 0;
		return 1;
	case STY_VEC:
		return a->u.vec.lanes == b->u.vec.lanes
			&& sigil_type_equal(a->u.vec.elem, b->u.vec.elem);
	case STY_MASK:
		return a->u.vec.lanes == b->u.vec.lanes;
	case STY_ALIAS:
		/* sigil_unalias() above makes this unreachable. */
		return 0;
	}
	return 0;
}

/* ptr(void) is the one deliberately type-erased pointer form. It can be
 * passed where a typed pointer is expected (and vice versa); all concrete
 * typed pointers otherwise require exact pointee equality. ptr(func), whose
 * element is NULL, is not an opaque data pointer. */
int
sigil_ptr_compatible(SigilType *actual, SigilType *expected)
{
	SigilType *a = sigil_unalias(actual);
	SigilType *e = sigil_unalias(expected);
	SigilType *ae, *ee;

	if (!a || !e || a->kind != STY_PTR || e->kind != STY_PTR)
		return 0;
	ae = sigil_unalias(a->u.ptr_elem);
	ee = sigil_unalias(e->u.ptr_elem);
	/* Function pointers have their own marker (NULL element) and remain
	 * distinct from every concrete data pointer. ptr(void), however, is
	 * the explicit erasure form for either data or function addresses, so
	 * recovering ptr(func) from ptr(void) is permitted. */
	if (!ae || !ee)
		return ae == ee || (ae && ae->kind == STY_VOID)
			|| (ee && ee->kind == STY_VOID);
	if ((ae && ae->kind == STY_VOID) || (ee && ee->kind == STY_VOID))
		return 1;
	/* An opaque pointer may itself be the pointee (for example,
	 * ptr(ptr(void)) reading a field declared ptr(u8)). Preserve that
	 * explicit erasure recursively, but never erase concrete types. */
	if (ae && ee && ae->kind == STY_PTR && ee->kind == STY_PTR)
		return sigil_ptr_compatible(ae, ee);
	return sigil_type_equal(a, e);
}

/* Compatibility for values whose aggregate representation is an address.
 * A struct/array/wide value can be supplied where a pointer to that exact
 * value is expected; otherwise pointer values use the explicit ptr(void)
 * erasure rule above. */
int
sigil_value_compatible(SigilType *actual, SigilType *expected)
{
	SigilType *a = sigil_unalias(actual);
	SigilType *e = sigil_unalias(expected);
	SigilType *pointee;

	if (!a || !e)
		return 0;
	if (e->kind == STY_PTR) {
		if (a->kind == STY_PTR)
			return sigil_ptr_compatible(a, e);
		if (!sigil_is_mem(a))
			return 0;
		pointee = sigil_unalias(e->u.ptr_elem);
		return (pointee && pointee->kind == STY_VOID)
			|| sigil_type_equal(a, e->u.ptr_elem);
	}
	/* Memory-class values are represented by their address in sigIL.
	 * At an aggregate-by-value call site, the source value is therefore
	 * ptr(T), while the declared argument type remains T. */
	if (sigil_is_mem(e) && a->kind == STY_PTR) {
		pointee = sigil_unalias(a->u.ptr_elem);
		return (pointee && pointee->kind == STY_VOID)
			|| sigil_type_equal(a->u.ptr_elem, e);
	}
	return sigil_type_equal(a, e);
}

/* Address-carried values need identity-preserving rewrites: this includes
 * ordinary pointers, aggregates, arrays and the wide-integer limb band. */
int
sigil_type_is_address(SigilType *ty)
{
	ty = sigil_unalias(ty);
	return ty && (ty->kind == STY_PTR || sigil_is_mem(ty));
}

/* Find the narrowest static type shared by two SSA incoming values. Concrete
 * pointer types only join when equal. An explicit ptr(void) input widens the
 * result to ptr(void), including recursively nested and function pointers. */
SigilType *
sigil_type_join(SigilType *a, SigilType *b)
{
	SigilType *aa, *bb, *ae, *be, *elem;

	if (sigil_type_equal(a, b))
		return sigil_unalias(a);
	aa = sigil_unalias(a);
	bb = sigil_unalias(b);
	if (!aa || !bb || aa->kind != STY_PTR || bb->kind != STY_PTR)
		return NULL;
	if (!sigil_ptr_compatible(aa, bb))
		return NULL;
	ae = sigil_unalias(aa->u.ptr_elem);
	be = sigil_unalias(bb->u.ptr_elem);
	if (!ae || !be) {
		if (!ae && !be)
			return aa;
		if (!ae && be->kind == STY_VOID)
			return bb;
		if (!be && ae->kind == STY_VOID)
			return aa;
		return NULL;
	}
	if (ae->kind == STY_VOID)
		return aa;
	if (be->kind == STY_VOID)
		return bb;
	elem = sigil_type_join(ae, be);
	return elem ? sigil_type_ptr(elem) : NULL;
}

/* Integer view of a type: int<N, s>, or char as u32. Returns 0 for
 * anything else. */
int
sigil_int_info(SigilType *t, uint *bits, int *sign)
{
	t = sigil_unalias(t);
	if (!t)
		return 0;
	if (t->kind == STY_INT) {
		*bits = t->u.integer.bits;
		*sign = t->u.integer.sign;
		return 1;
	}
	if (t->kind == STY_CHAR) {
		*bits = 32;
		*sign = 0;
		return 1;
	}
	return 0;
}

/* An integer above the native 64-bit band (book 30.10). */
int
sigil_is_wide(SigilType *t)
{
	t = sigil_unalias(t);
	return t && t->kind == STY_INT && t->u.integer.bits > 64;
}

/* Values passed by value through memory: their temps hold an address. */
int
sigil_is_mem(SigilType *t)
{
	return sigil_is_agg(t) || sigil_is_wide(t) || sigil_is_vec(t)
		|| sigil_is_mask(t);
}

/* Vectors and masks (book 29.15) are values in sigIL; until the backends
 * hold them in registers, sigil keeps each one in a slot of its own, the
 * way it keeps the limb band, so they ride the memory-value paths. */
int
sigil_is_vec(SigilType *t)
{
	t = sigil_unalias(t);
	return t && t->kind == STY_VEC;
}

int
sigil_is_mask(SigilType *t)
{
	t = sigil_unalias(t);
	return t && t->kind == STY_MASK;
}

int
sigil_is_q128(SigilType *t)
{
	t = sigil_unalias(t);
	return t && (t->kind == STY_VEC || t->kind == STY_MASK) && t->size == 16;
}

/* one whole SIMD register: 16 bytes (xmm/v) or 32 (ymm) */
int
sigil_is_qreg(SigilType *t)
{
	t = sigil_unalias(t);
	return t && (((t->kind == STY_VEC || t->kind == STY_MASK)
		&& (t->size == 16 || t->size == 32)) || t->kind == STY_F128);
}

/* i8..u64 and f32/f64 (book 29.15.1) */
int
sigil_is_lane_type(SigilType *t)
{
	t = sigil_unalias(t);
	if (!t)
		return 0;
	if (t->kind == STY_F32 || t->kind == STY_F64)
		return 1;
	return t->kind == STY_INT && (t->u.integer.bits == 8
		|| t->u.integer.bits == 16 || t->u.integer.bits == 32
		|| t->u.integer.bits == 64);
}

int
sigil_is_agg(SigilType *t)
{
	t = sigil_unalias(t);
	return t && (t->kind == STY_STRUCT || t->kind == STY_ARRAY
		|| t->kind == STY_UNION);
}

static uint64_t
align_up(uint64_t val, int align)
{
	if (align <= 1)
		return val;
	return (val + (align - 1)) & ~((uint64_t)align - 1);
}

/* one pointer type per element type: they are never changed once made
 * (qbe_ty is a cache), so every ptr(T) can be the same object */
SigilType *
sigil_type_ptr(SigilType *elem)
{
	static SigilType *ptrvoid;  /* ptr(NULL) */
	SigilType **slot = elem ? &elem->ptr_to : &ptrvoid;
	SigilType *t;

	if (*slot)
		return *slot;
	t = emalloc(sizeof *t);
	*slot = t;
	t->kind = STY_PTR;
	t->size = SIGIL_PTRSZ;
	t->align = SIGIL_PTRSZ;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.ptr_elem = elem;
	return t;
}

SigilType *
sigil_type_array(SigilType *elem, uint64_t count)
{
	SigilType *t = emalloc(sizeof *t);
	t->kind = STY_ARRAY;
	t->align = elem->align ? elem->align : 1;
	t->size = elem->size * count;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.array.elem = elem;
	t->u.array.count = count;
	return t;
}

/* vec<T, N>: N lanes of T, no padding, T's alignment (book 29.15.1) */
SigilType *
sigil_type_vec(SigilType *elem, uint lanes)
{
	SigilType *t = emalloc(sizeof *t);
	t->kind = STY_VEC;
	t->align = elem->align ? elem->align : 1;
	t->size = elem->size * lanes;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.vec.elem = elem;
	t->u.vec.lanes = lanes;
	return t;
}

/* mask<N> has no memory layout in sigIL; sigil's own slots hold one
 * byte (0 or 1) per lane */
SigilType *
sigil_type_mask(uint lanes)
{
	SigilType *t = emalloc(sizeof *t);
	t->kind = STY_MASK;
	t->align = 1;
	/* 2, 4 or 8 lanes: one 16-byte SIMD register, lane i filling 16/N
	 * bytes; otherwise one byte per lane (16 lanes per register); every
	 * lane all ones or all zeros (parse_vec.inc) */
	t->size = (lanes == 2 || lanes == 4 || lanes == 8) ? 16 : lanes;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.vec.elem = NULL;
	t->u.vec.lanes = lanes;
	return t;
}

SigilType *
sigil_type_struct(uint nfields, SigilType **fields, int packed)
{
	SigilType *t = emalloc(sizeof *t);
	uint i;
	uint64_t off = 0;
	int max_align = 1;

	t->kind = STY_STRUCT;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.structure.nfields = nfields;
	t->u.structure.fields = emalloc(nfields * sizeof(SigilType *));
	t->u.structure.offsets = emalloc(nfields * sizeof(uint64_t));

	for (i = 0; i < nfields; i++) {
		SigilType *f = fields[i];
		/* packed: every member starts where the previous one ended */
		int fa = packed ? 1 : (f->align ? f->align : 1);
		if (fa > max_align)
			max_align = fa;
		off = align_up(off, fa);
		t->u.structure.offsets[i] = off;
		t->u.structure.fields[i] = f;
		off += f->size;
	}
	t->align = packed ? 1 : max_align;
	t->size = packed ? off : align_up(off, max_align);
	return t;
}

/* An untagged union (book 26.4.3, 26.5): every member starts at byte 0, so
 * the layout is the largest member, aligned to the strictest one. */
SigilType *
sigil_type_overlap(uint nfields, SigilType **fields)
{
	SigilType *t = emalloc(sizeof *t);
	uint i;
	uint64_t max_sz = 0;
	int max_align = 1;

	t->kind = STY_STRUCT;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.structure.nfields = nfields;
	t->u.structure.fields = emalloc(nfields * sizeof(SigilType *));
	t->u.structure.offsets = emalloc(nfields * sizeof(uint64_t));

	for (i = 0; i < nfields; i++) {
		SigilType *f = fields[i];
		int fa = f->align ? f->align : 1;
		if (fa > max_align)
			max_align = fa;
		if (f->size > max_sz)
			max_sz = f->size;
		t->u.structure.offsets[i] = 0;
		t->u.structure.fields[i] = f;
	}
	t->align = max_align;
	t->size = align_up(max_sz, max_align);
	return t;
}

SigilType *
sigil_type_union(uint nvariants, SigilType **variants)
{
	/* Tagged union (book 12, 29.1.3): a u64 tag at byte 0, then the
	 * payload region sized/aligned for the largest variant. All variants
	 * share the payload offset, so the struct member of the SigilType
	 * union carries them (fields = variants, offsets[i] = payload
	 * start). `field ptr(@U) %p, i64 i` yields variant i's payload
	 * address; the tag is loaded/stored as an i64 through the union
	 * pointer itself. */
	SigilType *t = emalloc(sizeof *t);
	uint i;
	int max_align = 8; /* the tag word */
	uint64_t max_sz = 0, pay;

	t->kind = STY_UNION;
	t->qbe_cls = PCLS;
	t->qbe_ty = -1;
	t->u.structure.nfields = nvariants;
	t->u.structure.fields = emalloc(nvariants * sizeof(SigilType *));
	t->u.structure.offsets = emalloc(nvariants * sizeof(uint64_t));
	for (i = 0; i < nvariants; i++) {
		SigilType *v = variants[i];
		int va = v->align ? v->align : 1;
		if (va > max_align)
			max_align = va;
		if (v->size > max_sz)
			max_sz = v->size;
	}
	pay = align_up(8, max_align);
	for (i = 0; i < nvariants; i++) {
		t->u.structure.fields[i] = variants[i];
		t->u.structure.offsets[i] = pay;
	}
	t->align = max_align;
	t->size = align_up(pay + max_sz, max_align);
	return t;
}

SigilType *
sigil_type_alias(SigilTypes *ts, char *name, SigilType *target)
{
	SigilType *t = emalloc(sizeof *t);
	t->kind = STY_ALIAS;
	t->size = target->size;
	t->align = target->align;
	t->qbe_cls = target->qbe_cls;
	t->qbe_ty = -1;
	t->u.alias.name = sigil_strdup(name);
	t->u.alias.target = target;
	sigil_register_type(ts, name, t);
	return t;
}

/* QBE aggregate registration (lazy: only types passed or returned by
 * value need a typ[] entry). The QBE field list mirrors sigil's own
 * layout exactly — explicit FPad wherever sigil's offsets leave a gap, and
 * the size forced to sigil's — so QBE's ABI classification and copies see
 * the same bytes the sigIL code addresses. QBE stores alignment as log2
 * and scalar field lengths as byte sizes. */

typedef struct {
	Field *f;
	uint n;
	uint64_t off;
} FieldBuf;

static void
fb_add(FieldBuf *b, int type, uint len, uint64_t size)
{
	if (b->n < NField) {
		b->f[b->n].type = type;
		b->f[b->n].len = len;
		b->n++;
	} else if (b->n > 0) {
		/* out of field slots: fold the rest into trailing padding
		 * (only ever hit by large types, which QBE passes in memory) */
		b->f[b->n - 1].type = FPad;
		b->f[b->n - 1].len += size;
	}
	b->off += size;
}

static void
fb_pad_to(FieldBuf *b, uint64_t off)
{
	if (off > b->off)
		fb_add(b, FPad, (uint)(off - b->off), off - b->off);
}

static void fb_type(FieldBuf *b, SigilType *t);

static void
fb_type(FieldBuf *b, SigilType *t)
{
	uint i;
	uint64_t base;

	t = sigil_unalias(t);
	switch (t->kind) {
	case STY_INT:
		if (t->u.integer.bits <= 8)
			fb_add(b, Fb, 1, 1);
		else if (t->u.integer.bits <= 16)
			fb_add(b, Fh, 2, 2);
		else if (t->u.integer.bits <= 32)
			fb_add(b, Fw, 4, 4);
		else
			for (i = 0; i < t->size / 8; i++)
				fb_add(b, Fl, 8, 8);
		break;
	case STY_CHAR:
		fb_add(b, Fw, 4, 4);
		break;
	case STY_F32:
		fb_add(b, Fs, 4, 4);
		break;
	case STY_F64:
		fb_add(b, Fd, 8, 8);
		break;
	case STY_F128:
		fb_add(b, Fq, 16, 16);
		break;
	case STY_PTR:
		fb_add(b, Fl, 8, 8);
		break;
	case STY_ARRAY:
		base = b->off;
		for (i = 0; i < t->u.array.count && b->n < NField; i++)
			fb_type(b, t->u.array.elem);
		fb_pad_to(b, base + t->size);
		break;
	case STY_VEC:
		base = b->off;
		for (i = 0; i < t->u.vec.lanes && b->n < NField; i++)
			fb_type(b, t->u.vec.elem);
		fb_pad_to(b, base + t->size);
		break;
	case STY_MASK:
		base = b->off;
		for (i = 0; i < t->u.vec.lanes && b->n < NField; i++)
			fb_add(b, Fb, 1, 1);
		fb_pad_to(b, base + t->size);
		break;
	case STY_STRUCT:
		base = b->off;
		for (i = 0; i < t->u.structure.nfields; i++) {
			fb_pad_to(b, base + t->u.structure.offsets[i]);
			fb_type(b, t->u.structure.fields[i]);
		}
		fb_pad_to(b, base + t->size);
		break;
	case STY_UNION:
		/* a union nested in an aggregate: opaque bytes (classified as
		 * integer), with the tag word as a long */
		base = b->off;
		fb_add(b, Fl, 8, 8);
		fb_pad_to(b, base + t->size);
		break;
	default:
		break;
	}
}

static int
log2_align(int align)
{
	int l = 0;
	while ((1 << l) < align)
		l++;
	/* QBE's arm64 ABI rejects alignments above 8; sigil keeps its own
	 * (larger) alignment for layout, and the size below is sigil's. */
	return l > 3 ? 3 : l;
}

int
sigil_qbe_ty(SigilType *t)
{
	SigilType *u = sigil_unalias(t);
	uint i, nlist;
	int idx;
	Typ *ty;
	FieldBuf b;

	if (t->qbe_ty >= 0)
		return t->qbe_ty;
	if (u != t) {
		t->qbe_ty = sigil_qbe_ty(u);
		return t->qbe_ty;
	}
	nlist = u->kind == STY_UNION ? u->u.structure.nfields : 1;
	idx = ntyp++;
	vgrow(&typ, ntyp);
	ty = &typ[idx];
	memset(ty, 0, sizeof *ty);
	ty->name = strf(PHeap, "sigil_ty_%d", idx);
	ty->isunion = u->kind == STY_UNION && nlist > 1;
	for (i = 16; i <= (uint)u->align; i *= 2)
		ty->calign = ty->calign ? ty->calign + 1 : 4;
	ty->nunion = nlist;
	ty->fields = vnew(nlist, sizeof ty->fields[0], PHeap);
	for (i = 0; i < nlist; i++) {
		b.f = ty->fields[i];
		b.n = 0;
		b.off = 0;
		if (u->kind == STY_UNION) {
			/* each variant is one QBE field list: tag, pad, payload */
			fb_add(&b, Fl, 8, 8);
			fb_pad_to(&b, u->u.structure.offsets[i]);
			fb_type(&b, u->u.structure.fields[i]);
			fb_pad_to(&b, u->size);
		} else if (u->kind == STY_INT) {
			fb_type(&b, u);
		} else {
			fb_type(&b, u);
		}
		b.f[b.n].type = FEnd;
		b.f[b.n].len = 0;
	}
	ty->size = u->size;
	ty->align = log2_align(u->align);
	u->qbe_ty = idx;
	return idx;
}

SigilType *
sigil_find_type(SigilTypes *ts, char *name)
{
	NamedType *nt;
	for (nt = ts->named[hash(name) & (SIGIL_NTBUCKETS - 1)]; nt; nt = nt->hnext) {
		if (strcmp(nt->name, name) == 0)
			return nt->type;
	}
	return NULL;
}

void
sigil_register_type(SigilTypes *ts, char *name, SigilType *ty)
{
	NamedType *nt = emalloc(sizeof *nt);
	uint h;

	nt->name = sigil_strdup(name);
	nt->type = ty;
	h = hash(nt->name) & (SIGIL_NTBUCKETS - 1);
	nt->hnext = ts->named[h];
	ts->named[h] = nt;
}
