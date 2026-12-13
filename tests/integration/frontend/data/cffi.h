/* C declarations for use header (book 26.4.3, 26.5): aggregates, a global
   variable, and functions taking and returning a struct by value. */
#ifndef CFFI_H
#define CFFI_H

#define CFFI_TAG 7

struct vec2 {
    int x;
    int y;
};

struct body {
    struct vec2 lo;
    struct vec2 hi;
    unsigned char flags;
    char name[4];
};

union scalar {
    int i;
    float f;
    long l;
};

struct tagged {
    unsigned char tag;
    union scalar v;
};

/* C representation of a payload-bearing Sigma enum: tag plus an aligned
   payload union. The frontend test checks this projection by value. */
union cffi_tagged_payload {
    unsigned long long number;
    double real;
};
struct cffi_tagged_enum {
    unsigned int tag;
    union cffi_tagged_payload payload;
};
struct cffi_tagged_enum cffi_tagged_enum_roundtrip(struct cffi_tagged_enum value);
struct cffi_tagged_enum cffi_tagged_enum_make_number(unsigned int tag, unsigned long long number);
struct cffi_tagged_enum cffi_sigma_tagged_make(unsigned int tag, unsigned long long number);
unsigned long long cffi_tagged_enum_number(struct cffi_tagged_enum value);
unsigned int cffi_tagged_enum_size(void);
unsigned int cffi_tagged_enum_payload_offset(void);
unsigned int cffi_tagged_enum_alignment(void);

struct __attribute__((packed)) packed_rec {
    char a;
    long b;
    short c;
};

enum shade { SHADE_LOW, SHADE_MID, SHADE_HIGH };

enum sparse_mode {
    SPARSE_MODE_LOW = 3,
    SPARSE_MODE_HIGH = 99
};

enum alias_mode {
    ALIAS_MODE_FIRST = 4,
    ALIAS_MODE_SECOND = 4,
    ALIAS_MODE_LAST = 10
};

int cffi_sparse_value(enum sparse_mode mode);

extern int cffi_counter;

struct vec2 cffi_shift(struct vec2 v);
int cffi_area(struct body b);
long cffi_sum(union scalar s);

#endif
