/* C aggregates for use header (book 26.4.3): bitfields, bitfield layouts
   that a store can represent exactly, and function-pointer members. */
#ifndef CFFI_BITS_H
#define CFFI_BITS_H

/* three bitfields of one unsigned: one unit of storage */
struct bf_bits {
    unsigned a : 3;
    unsigned b : 5;
    unsigned c : 24;
};

/* two fields that do not fit in one unit: a second unit starts */
struct bf_span {
    unsigned x : 20;
    unsigned y : 20;
};

/* an unnamed zero-width bitfield ends the unit in use */
struct bf_zero {
    unsigned a : 1;
    unsigned : 0;
    unsigned b : 5;
};

/* a member before the run */
struct bf_mid {
    int n;
    unsigned x : 3;
    unsigned y : 2;
};

/* a member after the run, and a second run */
struct bf_after {
    unsigned a : 3;
    int n;
    unsigned b : 5;
};

/* a run whose unit the members after it share, as in a network header */
struct bf_hdr {
    unsigned int ihl : 4;
    unsigned int version : 4;
    unsigned char tos;
    unsigned short tot_len;
    unsigned int seq;
};

/* packed: the bits are contiguous */
struct __attribute__((packed)) bf_packed {
    char c;
    unsigned a : 7;
    unsigned b : 9;
};

/* a union's members share their first byte */
union bf_union {
    unsigned a : 3;
    unsigned b : 5;
    unsigned c : 20;
};

/* function pointers cross the boundary as raw pointers */
struct fp_holder {
    int (*fn)(int);
    void (*cb)(void);
};

struct fp_arr {
    char tag;
    int (*slots[3])(int);
};

struct bf_bits cffi_bits_make(void);
struct bf_hdr cffi_bits_hdr_make(void);
struct bf_packed cffi_bits_packed_make(void);
union bf_union cffi_bits_union_make(void);
struct bf_after cffi_bits_after_make(void);
struct fp_holder cffi_bits_fp_make(void);
unsigned cffi_bits_hdr_tos(struct bf_hdr h);
unsigned cffi_bits_hdr_seq(struct bf_hdr h);
unsigned cffi_bits_read_a(struct bf_bits s);
unsigned cffi_bits_read_b(struct bf_bits s);
unsigned cffi_bits_read_c(struct bf_bits s);
unsigned cffi_bits_union_b(union bf_union s);
int cffi_bits_after_n(struct bf_after s);
int cffi_bits_fp_call(struct fp_holder s);

#endif
