#ifndef CFFI_ENUM_OVERFLOW_H
#define CFFI_ENUM_OVERFLOW_H

#include <stddef.h>

/* GCC-compatible C enum ABI: positive-only values use unsigned backing;
   values beyond the 32-bit range promote the compatible type to long. */
enum cffi_enum_overflow {
    CFFI_ENUM_TOO_WIDE = 4294967296LL
};

enum cffi_enum_signed_wide {
    CFFI_ENUM_NEGATIVE = -2147483649LL,
    CFFI_ENUM_POSITIVE = 2147483648LL
};

enum cffi_enum_signed32 {
    CFFI_ENUM_NEGATIVE_32 = -7
};

enum cffi_enum_u64 {
    CFFI_ENUM_U64_PRE_MAX = 18446744073709551614ULL,
    CFFI_ENUM_U64_MAX = 18446744073709551615ULL
};

static inline enum cffi_enum_overflow
cffi_enum_overflow_roundtrip(enum cffi_enum_overflow value) {
    return value;
}

static inline enum cffi_enum_signed_wide
cffi_enum_signed_roundtrip(enum cffi_enum_signed_wide value) {
    return value;
}

static inline enum cffi_enum_signed32
cffi_enum_signed32_roundtrip(enum cffi_enum_signed32 value) {
    return value;
}

static inline enum cffi_enum_u64
cffi_enum_u64_roundtrip(enum cffi_enum_u64 value) {
    return value;
}

static inline unsigned long cffi_enum_u64_constant(void) {
    return CFFI_ENUM_U64_MAX;
}

static inline unsigned long cffi_enum_overflow_size(void) {
    return sizeof(enum cffi_enum_overflow);
}

static inline unsigned long cffi_enum_signed_size(void) {
    return sizeof(enum cffi_enum_signed_wide);
}

struct cffi_enum_holder {
    unsigned char prefix;
    enum cffi_enum_overflow wide;
    enum cffi_enum_signed_wide signed_value;
};

static inline unsigned long cffi_enum_positive_constant(void) {
    return CFFI_ENUM_TOO_WIDE;
}

static inline long cffi_enum_negative_constant(void) {
    return CFFI_ENUM_NEGATIVE;
}

static inline long cffi_enum_mixed_positive_constant(void) {
    return CFFI_ENUM_POSITIVE;
}

static inline struct cffi_enum_holder
cffi_enum_holder_roundtrip(struct cffi_enum_holder value) {
    return value;
}

static inline unsigned long cffi_enum_holder_size(void) {
    return sizeof(struct cffi_enum_holder);
}

static inline unsigned long cffi_enum_holder_wide_offset(void) {
    return offsetof(struct cffi_enum_holder, wide);
}

static inline unsigned long cffi_enum_holder_signed_offset(void) {
    return offsetof(struct cffi_enum_holder, signed_value);
}

#endif
