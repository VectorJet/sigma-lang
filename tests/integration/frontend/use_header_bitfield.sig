// use header bitfields and function-pointer members (book 26.4.3): a C
// bitfield arrives as integer storage at its exact bit position, and a
// function pointer as a raw pointer, so the store keeps C's layout. The C
// bodies come from an internc block (book 26.4.1).
// expect-out: 4 8 8 8 12 3 4 16 32
// expect-out: 4 1 4 8 8
// expect-out: 69 16 7
// expect-out: 5 17 100000
// expect-out: 25600141
// expect-out: 3 51300
// expect-out: 21
// expect-out: 9
// expect-out: 43
use[std::io];
use header "data/cffi_bits.h" as c;
// one byte, then T: sizeof(w) - sizeof(T) is T's alignment
store w_bits { c: i8; v: c::bf_bits; };
store w_packed { c: i8; v: c::bf_packed; };
store w_after { c: i8; v: c::bf_after; };
store w_fp { c: i8; v: c::fp_holder; };
internc {
    #include "data/cffi_bits.h"

    static int cffi_bits_inc(int v) { return v + 1; }
    static void cffi_bits_nothing(void) { }

    struct bf_bits cffi_bits_make(void) {
        struct bf_bits s = {0};
        s.a = 5;
        s.b = 17;
        s.c = 100000;
        return s;
    }

    struct bf_packed cffi_bits_packed_make(void) {
        struct bf_packed s = {0};
        s.c = 3;
        s.a = 100;
        s.b = 400;
        return s;
    }

    union bf_union cffi_bits_union_make(void) {
        union bf_union u = {0};
        u.b = 21;
        return u;
    }

    struct bf_after cffi_bits_after_make(void) {
        struct bf_after s = {0};
        s.a = 3;
        s.n = 9;
        s.b = 11;
        return s;
    }

    struct fp_holder cffi_bits_fp_make(void) {
        struct fp_holder h = { cffi_bits_inc, cffi_bits_nothing };
        return h;
    }

    struct bf_hdr cffi_bits_hdr_make(void) {
        struct bf_hdr h = {0};
        h.ihl = 5;
        h.version = 4;
        h.tos = 16;
        h.tot_len = 60;
        h.seq = 7;
        return h;
    }

    unsigned cffi_bits_hdr_tos(struct bf_hdr h) { return h.tos; }
    unsigned cffi_bits_hdr_seq(struct bf_hdr h) { return h.seq; }
    unsigned cffi_bits_read_a(struct bf_bits s) { return s.a; }
    unsigned cffi_bits_read_b(struct bf_bits s) { return s.b; }
    unsigned cffi_bits_read_c(struct bf_bits s) { return s.c; }
    unsigned cffi_bits_union_b(union bf_union s) { return s.b; }
    int cffi_bits_after_n(struct bf_after s) { return s.n; }
    int cffi_bits_fp_call(struct fp_holder s) { return s.fn(41) + (s.cb != 0); }
}
#[unsafe_ffi]
func main[] {
    io::print[
        sizeof(c::bf_bits),
        " ",
        sizeof(c::bf_span),
        " ",
        sizeof(c::bf_zero),
        " ",
        sizeof(c::bf_mid),
        " ",
        sizeof(c::bf_after),
        " ",
        sizeof(c::bf_packed),
        " ",
        sizeof(c::bf_union),
        " ",
        sizeof(c::fp_holder),
        " ",
        sizeof(c::fp_arr),
        "\n",
        sizeof(w_bits) - sizeof(c::bf_bits),
        " ",
        sizeof(w_packed) - sizeof(c::bf_packed),
        " ",
        sizeof(w_after) - sizeof(c::bf_after),
        " ",
        sizeof(w_fp) - sizeof(c::fp_holder),
        " ",
        sizeof(c::bf_hdr),
        "\n",
    ];
    // C puts the members after a run inside the unit it allocated: the
    // storage covers the run's bits only, and the store is still C's size
    expr hd = c::cffi_bits_hdr_make[];
    io::print[hd._bits0, " ", hd.tos, " ", c::cffi_bits_hdr_seq[hd], "\n"];
    // bit i of the C object is bit i of the store: a struct whose storage
    // a_bits(5) b_bits(17) c_bits(100000) gives is read by C's accessors
    expr v = c::bf_bits[_bits0 = 25600141];
    io::print[c::cffi_bits_read_a[v], " ", c::cffi_bits_read_b[v], " ", c::cffi_bits_read_c[v], "\n"];
    // and what C writes is in the storage at the same bits
    expr m = c::cffi_bits_make[];
    io::print[m._bits0, "\n"];
    // a packed run is one storage field: char c = 3, then a = 100 in the
    // first 7 bits and b = 400 in the next 9 (400 << 7 + 100)
    expr p = c::cffi_bits_packed_make[];
    io::print[p.c, " ", p._bits0, "\n"];
    // a union's bitfield members share their first bytes
    expr u = c::cffi_bits_union_make[];
    io::print[c::cffi_bits_union_b[u], "\n", c::cffi_bits_after_n[c::cffi_bits_after_make[]], "\n"];
    // a function pointer member round-trips through C
    io::print[c::cffi_bits_fp_call[c::cffi_bits_fp_make[]], "\n"];
}
