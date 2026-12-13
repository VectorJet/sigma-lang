// C enums retain their GCC-compatible 32- or 64-bit signed/unsigned backing.
// expect-out: 8 8 8 8 4294967296 4294967296 -2147483649 -2147483649
// expect-out: 4294967296 -2147483649 2147483648
// expect-out: 24 24 8 16 4294967296 -2147483649
// expect-out: 4 -7 -7
// expect-out: 8 18446744073709551614 18446744073709551615 18446744073709551614 18446744073709551615 18446744073709551615
use[std::io];
use header "data/cffi_enum_overflow.h" as c;

#[unsafe_ffi]
func main[] {
    expr wide = c::cffi_enum_overflow_roundtrip[c::cffi_enum_overflow.CFFI_ENUM_TOO_WIDE];
    expr signed = c::cffi_enum_signed_roundtrip[c::cffi_enum_signed_wide.CFFI_ENUM_NEGATIVE];
    expr signed32 = c::cffi_enum_signed32_roundtrip[c::cffi_enum_signed32.CFFI_ENUM_NEGATIVE_32];
    io::print[
        sizeof(c::cffi_enum_overflow),
        " ",
        c::cffi_enum_overflow_size[],
        " ",
        sizeof(c::cffi_enum_signed_wide),
        " ",
        c::cffi_enum_signed_size[],
        " ",
        c::CFFI_ENUM_TOO_WIDE,
        " ",
        wide.tag,
        " ",
        c::CFFI_ENUM_NEGATIVE,
        " ",
        signed.tag,
        "\n",
        c::cffi_enum_positive_constant[],
        " ",
        c::cffi_enum_negative_constant[],
        " ",
        c::cffi_enum_mixed_positive_constant[],
        "\n",
    ];
    expr holder = c::cffi_enum_holder[
        prefix = 7,
        wide = c::cffi_enum_overflow.CFFI_ENUM_TOO_WIDE,
        signed_value = c::cffi_enum_signed_wide.CFFI_ENUM_NEGATIVE
    ];
    expr echoed_holder = c::cffi_enum_holder_roundtrip[holder];
    io::print[
        sizeof(c::cffi_enum_holder),
        " ",
        c::cffi_enum_holder_size[],
        " ",
        c::cffi_enum_holder_wide_offset[],
        " ",
        c::cffi_enum_holder_signed_offset[],
        " ",
        echoed_holder.wide.tag,
        " ",
        echoed_holder.signed_value.tag,
        "\n",
        sizeof(c::cffi_enum_signed32),
        " ",
        signed32.tag,
        " ",
        c::CFFI_ENUM_NEGATIVE_32,
        "\n",
    ];

    expr pre_max = c::cffi_enum_u64_roundtrip[c::cffi_enum_u64.CFFI_ENUM_U64_PRE_MAX];
    expr u64 = c::cffi_enum_u64_roundtrip[c::cffi_enum_u64.CFFI_ENUM_U64_MAX];
    io::print[
        sizeof(c::cffi_enum_u64),
        " ",
        pre_max.tag,
        " ",
        u64.tag,
        " ",
        c::CFFI_ENUM_U64_PRE_MAX,
        " ",
        c::CFFI_ENUM_U64_MAX,
        " ",
        c::cffi_enum_u64_constant[],
        "\n",
    ];
}
