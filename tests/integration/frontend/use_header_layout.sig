// use header aggregates (book 26.4.3, 26.5): a C struct, union, enum, and
// global arrive as Sigma entities with C layout, so their sizes match the
// compiler's and a struct crosses the boundary by value. The C bodies come
// from an internc block (book 26.4.1).
// expect-out: 8 24 8 16 11 4
// expect-out: 3 4 52
// expect-out: 9 42 2
// expect-out: 4 3 99 99
// expect-out: 4 4
// expect-out: 16 16 8 8 42 1 42
use[std::io];
use header "data/cffi.h" as c;
internc {
    #include <stddef.h>
    #include "data/cffi.h"

    int cffi_counter = 42;

    struct vec2 cffi_shift(struct vec2 v) {
        v.x += 1;
        v.y += 1;
        return v;
    }

    int cffi_area(struct body b) {
        return (b.hi.x - b.lo.x) * (b.hi.y - b.lo.y) + b.flags;
    }

    long cffi_sum(union scalar s) { return s.l; }

    int cffi_sparse_value(enum sparse_mode mode) { return (int)mode; }

    struct cffi_tagged_enum cffi_tagged_enum_roundtrip(struct cffi_tagged_enum value) {
        return value;
    }
    struct cffi_tagged_enum cffi_tagged_enum_make_number(unsigned int tag, unsigned long long number) {
        struct cffi_tagged_enum value;
        value.tag = tag;
        value.payload.number = number;
        return value;
    }
    int cffi_sigma_tagged_accept(struct cffi_tagged_enum value) {
        return value.tag == 7 && value.payload.number == 42;
    }
    struct cffi_tagged_enum cffi_sigma_tagged_make(unsigned int tag, unsigned long long number) {
        return cffi_tagged_enum_make_number(tag, number);
    }
    unsigned long long cffi_tagged_enum_number(struct cffi_tagged_enum value) {
        return value.payload.number;
    }
    unsigned int cffi_tagged_enum_size(void) {
        return sizeof(struct cffi_tagged_enum);
    }
    int cffi_tagged_enum_payload_offset(void) {
        return (int)offsetof(struct cffi_tagged_enum, payload);
    }
    int cffi_tagged_enum_alignment(void) {
        return (int)_Alignof(struct cffi_tagged_enum);
    }
}
foreign "C" {
    func cffi_sigma_tagged_accept[value: TaggedC] return[i32];
    func cffi_sigma_tagged_make[tag: u32, number: u64] return[TaggedC];
}
store[enum, u32] TaggedC {
    Number[i64] = 7;
    Real[f64] = 9;
}
#[unsafe_ffi]
func sparse_code[m: c::sparse_mode] return[i64] {
    return match m {
        c::sparse_mode.SPARSE_MODE_LOW => 3,
        c::sparse_mode.SPARSE_MODE_HIGH => 99,
    };
}
func alias_code[m: c::alias_mode] return[i64] {
    return match m {
        c::alias_mode.ALIAS_MODE_SECOND => 4,
        c::alias_mode.ALIAS_MODE_LAST => 10,
    };
}
#[unsafe_ffi]
func main[] {
    io::print[
        sizeof(c::vec2),
        " ",
        sizeof(c::body),
        " ",
        sizeof(c::scalar),
        " ",
        sizeof(c::tagged),
        " ",
        sizeof(c::packed_rec),
        " ",
        sizeof(c::shade),
        "\n",
    ];
    // a struct in and a struct out, by value
    expr v = c::vec2[x = 2, y = 3];
    expr s = c::cffi_shift[v];
    io::print[s.x, " ", s.y, " "];
    // nested struct fields, a byte, and a fixed array
    expr b = c::body[lo = c::vec2[x = 1, y = 2], hi = c::vec2[x = 8, y = 9], flags = 3];
    io::print[c::cffi_area[b], "\n"];
    // a union's members share their first byte
    expr u = c::scalar[l = 9];
    io::print[c::cffi_sum[u], " "];
    // a global variable and an enum constant
    io::print[
        c::cffi_counter,
        " ",
        c::SHADE_HIGH,
        "\n",
        sizeof(c::sparse_mode),
        " ",
        sparse_code[c::sparse_mode.SPARSE_MODE_LOW],
        " ",
        sparse_code[c::sparse_mode.SPARSE_MODE_HIGH],
        " ",
        c::cffi_sparse_value[c::sparse_mode.SPARSE_MODE_HIGH],
        "\n",
        sizeof(c::alias_mode),
        " ",
        alias_code[c::alias_mode.ALIAS_MODE_SECOND],
        "\n",
    ];
    expr tagged = c::cffi_tagged_enum_make_number[7, 42];
    expr echoed_tagged = c::cffi_tagged_enum_roundtrip[tagged];
    io::print[
        sizeof(TaggedC),
        " ",
        c::cffi_tagged_enum_size[],
        " ",
        c::cffi_tagged_enum_payload_offset[],
        " ",
        c::cffi_tagged_enum_alignment[],
        " ",
        c::cffi_tagged_enum_number[echoed_tagged],
        " ",
        cffi_sigma_tagged_accept[TaggedC.Number[42]],
        " ",
    ];
    match cffi_sigma_tagged_make[7, 42] {
        TaggedC.Number[n] => io::out[n],
        TaggedC.Real[r] => io::out[r as i64],
    };
    io::print["\n"];
}
