#ifndef SIGIL_H
#define SIGIL_H

#include "all.h"

enum {
	Ksb = 4, /* matches Oarg/Opar/Jret */
	Kub,
	Ksh,
	Kuh,
	Kc,
	K0,
};

extern uint ntyp;

typedef enum {
	STY_VOID,
	STY_INT,     /* int<bits, sign> (book 29.1.1): i1, i8 ... u128, i7, u256 */
	STY_CHAR,
	STY_F32,
	STY_F64,
	STY_F128,    /* binary128: only a field of an aggregate (C long double) */
	STY_PTR,
	STY_ARRAY,
	STY_STRUCT,
	STY_UNION,
	STY_ALIAS,
	STY_VEC,     /* vec<T, N> (book 29.15) */
	STY_MASK,    /* mask<N> */
} SigilTypeKind;

typedef struct SigilType SigilType;

struct SigilType {
	SigilTypeKind kind;
	uint64_t size;
	int align;
	int qbe_cls; /* Kw, Kl, Ks, Kd; Kl for aggregates (a pointer); K0 */
	int qbe_ty;  /* index in QBE's typ[] once registered (sigil_qbe_ty), or -1 */
	SigilType *ptr_to; /* sigil_type_ptr of this type, once made (shared) */
	union {
		struct {
			uint bits;
			int sign;
		} integer;           /* STY_INT */
		SigilType *ptr_elem; /* STY_PTR */
		struct {
			SigilType *elem;
			uint64_t count;
		} array;             /* STY_ARRAY */
		struct {
			uint nfields;
			SigilType **fields;
			uint64_t *offsets;
		} structure;         /* STY_STRUCT; STY_UNION reuses it
		                      * (fields = variants, offsets[i] =
		                      * payload offset, tag at byte 0) */
		struct {
			char *name;
			SigilType *target;
		} alias;             /* STY_ALIAS */
		struct {
			SigilType *elem; /* NULL for STY_MASK */
			uint lanes;
		} vec;               /* STY_VEC, STY_MASK */
	} u;
};

/* Integer widths are unbounded in the IR (book 29.1.1); this is only the
 * implementation's resource limit (16M bits = 2 MiB per value). */
#define SIGIL_MAX_INT_BITS (1u << 24)

/* Lane-count resource limit of vec<T, N> and mask<N> (book 29.15.1). */
#define SIGIL_MAX_LANES 4096u

/* The primitive types with one fixed layout (never changed). */
extern SigilType sigil_prim_void, sigil_prim_char, sigil_prim_f32, sigil_prim_f64,
	sigil_prim_f128;
#define stype_void (&sigil_prim_void)
#define stype_char (&sigil_prim_char)
#define stype_f32  (&sigil_prim_f32)
#define stype_f64  (&sigil_prim_f64)
#define stype_f128 (&sigil_prim_f128)

/* The target's pointer width (4 or 8 bytes) and class: pointers, and the
 * address temps that stand for aggregates and wide integers, are class
 * Kw on a 32-bit target and Kl on a 64-bit one. */
#define SIGIL_PTRSZ (T.ptrsz == 4 ? 4 : 8)
#define PCLS (T.ptrsz == 4 ? Kw : Kl)

/* One compilation's types (SigilUnit.types): the named ones, by name, the
 * latest registration first in each chain (every --avail input declares
 * the types it uses again, so there are thousands), and the interned
 * int<N, s>, so equal widths compare equal by pointer. */
#define SIGIL_NTBUCKETS 4096
typedef struct SigilTypes {
	struct NamedType *named[SIGIL_NTBUCKETS];
	struct IntType *ints;
	SigilType *i1, *i8, *u8, *i16, *u16, *i32, *u32, *i64, *u64, *i128, *u128;
} SigilTypes;

void sigil_init_types(SigilTypes *ts); /* a new input: no named types yet */
SigilType *sigil_type_int(SigilTypes *ts, uint bits, int sign); /* interned */
SigilType *sigil_type_int_new(uint bits, int sign); /* a fresh, equal one */
SigilType *sigil_type_ptr(SigilType *elem);
SigilType *sigil_type_array(SigilType *elem, uint64_t count);
SigilType *sigil_type_vec(SigilType *elem, uint lanes);
SigilType *sigil_type_mask(uint lanes);
int sigil_is_lane_type(SigilType *t);
int sigil_is_q128(SigilType *t); /* a 16-byte vec<T, N> or mask<N> (one SIMD register) */
int sigil_is_qreg(SigilType *t); /* 16 or 32 bytes: one xmm/v or ymm register */
SigilType *sigil_type_struct(uint nfields, SigilType **fields, int packed);
SigilType *sigil_type_overlap(uint nfields, SigilType **fields);
SigilType *sigil_type_union(uint nvariants, SigilType **variants);
SigilType *sigil_type_alias(SigilTypes *ts, char *name, SigilType *target); /* registered in ts */
SigilType *sigil_find_type(SigilTypes *ts, char *name);
void sigil_register_type(SigilTypes *ts, char *name, SigilType *ty);
SigilType *sigil_unalias(SigilType *t);
int sigil_type_equal(SigilType *a, SigilType *b);
int sigil_ptr_compatible(SigilType *actual, SigilType *expected);
int sigil_value_compatible(SigilType *actual, SigilType *expected);
int sigil_type_is_address(SigilType *ty);
SigilType *sigil_type_join(SigilType *a, SigilType *b);
int sigil_qbe_ty(SigilType *t);
int sigil_is_agg(SigilType *t);
int sigil_is_vec(SigilType *t);   /* vec<T, N> */
int sigil_is_mask(SigilType *t);  /* mask<N> */
int sigil_int_info(SigilType *t, uint *bits, int *sign);
int sigil_is_wide(SigilType *t);
int sigil_is_mem(SigilType *t);

/* Limb band (sigil_wide.c) */
int sigil_wide_literal(const char *s, uint64_t *limbs, uint nl);
void sigil_wide_canon(uint64_t *limbs, uint bits, int sign);
extern const char sigil_wide_prelude[];

/* Portable ops (sigil_rt.c) */
extern int sigil_cas_used;
extern int sigil_fence_used;
void sigil_emit_portable(FILE *f);

/* sigIL Parser Entry Point */
SigilUnit *sigil_unit_new(void);
void parse_sigil(SigilUnit *unit, FILE *f, char *path, Sink *sink, ParseMode mode);
void sigil_finish(SigilUnit *unit, Sink *sink);
void sigil_emit_tlsgd(SigilUnit *unit, FILE *);
void sigil_emit_weak(SigilUnit *unit, FILE *);

#endif /* SIGIL_H */
