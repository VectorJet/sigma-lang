// std/fmt/value — erased primitive-value dispatch. Kept separate from the
// parser and the presentation algorithms so custom formatter support can be
// added without changing the format-string grammar.

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::fmt::integer];
use[std::fmt::text];
use[std::fmt::custom];
use[std::fmt::pointer];
use[write_float from std::fmt::fp];
use[std::io::writer];
use[std::core::integers];

private @unsafe func any_id[v: noescape any] return[i64] {
    return deref[bitcast[addr[v] as rawptr, ptr[i64]]];
}

private @unsafe func any_at[v: noescape any] return[rawptr] {
    return deref[bitcast[bitcast[addr[v] as rawptr, i64] +% 8, rawptr], rawptr];
}

// Dynamic width and precision arguments must be integer values. Unsigned
// values outside i64's positive range are rejected rather than wrapping.
// unsafe: address must point to a live value whose representation matches the supplied erased type id.
internal @unsafe func integer_argument_at[id: i64, address: i64] return[i64!error::FormatError] {
    expr p           = bitcast[address, rawptr];
    expr si8: i8     = 0;
    expr si16: i16   = 0;
    expr si32: i32   = 0;
    expr si64: i64   = 0;
    expr si128: i128 = 0;
    expr ui8: u8     = 0;
    expr ui16: u16   = 0;
    expr ui32: u32   = 0;
    expr ui64: u64   = 0;
    expr ui128: u128 = 0;
    if[id == any_id[si8]] { return Ok[deref[p, i8] as i64]; };
    if[id == any_id[si16]] { return Ok[deref[p, i16] as i64]; };
    if[id == any_id[si32]] { return Ok[deref[p, i32] as i64]; };
    if[id == any_id[si64]] { return Ok[deref[p, i64]]; };
    if[id == any_id[ui8]] { return Ok[deref[p, u8] as i64]; };
    if[id == any_id[ui16]] { return Ok[deref[p, u16] as i64]; };
    if[id == any_id[ui32]] { return Ok[deref[p, u32] as i64]; };
    if[id == any_id[ui64]] {
        if[deref[p, u64] > 9223372036854775807 as u64] {
            return Err[error::FormatError.LimitExceeded];
        };
        return Ok[deref[p, u64] as i64];
    };
    if[id == any_id[si128]] {
        expr wide = deref[p, i128];
        if[wide > 9223372036854775807 as i128 || wide < (0 - 9223372036854775807 - 1) as i128] {
            return Err[error::FormatError.LimitExceeded];
        };
        return Ok[wide as i64];
    };
    if[id == any_id[ui128]] {
        expr wide = deref[p, u128];
        if[wide > 9223372036854775807 as u128] {
            return Err[error::FormatError.LimitExceeded];
        };
        return Ok[wide as i64];
    };
    return Err[error::FormatError.InvalidFormat];
}

// unsafe: the erased payload address is dereferenced according to the runtime type id of the live any value.
internal @unsafe func integer_argument[v: noescape any] return[i64!error::FormatError] {
    return integer_argument_at[any_id[v], bitcast[any_at[v], i64]];
}

private @unsafe func write_cstr[
    w: writer::writer,
    p: noescape rawptr,
    options: spec::FormatSpec,
] return[i64!error::FormatError] {
    if[bitcast[p, i64] == 0] {
        return text::write_text[w, options, "(null)"];
    };
    mut n: i64 = 0;
    limit[deref[bitcast[bitcast[p, i64] + n, rawptr], u8] != 0] {
        set n += 1;
    };
    expr s = view[bitcast[p, ptr[u8]], n] as str;
    return text::write_text[w, options, s];
}

// Go's `%T` type presentation. The type names are Sigma spellings rather
// than implementation-specific LLVM/backend names.
func type_name[value: noescape any] return[str] {
    @unsafe {
        expr id                                = any_id[value];
        expr si8: i8                           = 0;
        expr si16: i16                         = 0;
        expr si32: i32                         = 0;
        expr si64: i64                         = 0;
        expr si128: i128                       = 0;
        expr ui8: u8                           = 0;
        expr ui16: u16                         = 0;
        expr ui32: u32                         = 0;
        expr ui64: u64                         = 0;
        expr ui128: u128                       = 0;
        expr fl: f64                           = 0.0;
        expr fl32: f32                         = 0.0;
        expr bl: bool                          = false;
        expr ch: char                          = 'a';
        expr str_value: str                    = "";
        expr cstr_value: cstr                  = "";
        expr custom_value: custom::CustomValue = custom::custom_probe[];
        expr pointer_value: pointer::Pointer   = pointer::Pointer[address = 0];
        if[id == any_id[si8]] { return "i8"; };
        if[id == any_id[si16]] { return "i16"; };
        if[id == any_id[si32]] { return "i32"; };
        if[id == any_id[si64]] { return "i64"; };
        if[id == any_id[si128]] { return "i128"; };
        if[id == any_id[ui8]] { return "u8"; };
        if[id == any_id[ui16]] { return "u16"; };
        if[id == any_id[ui32]] { return "u32"; };
        if[id == any_id[ui64]] { return "u64"; };
        if[id == any_id[ui128]] { return "u128"; };
        if[id == any_id[fl]] { return "f64"; };
        if[id == any_id[fl32]] { return "f32"; };
        if[id == any_id[bl]] { return "bool"; };
        if[id == any_id[ch]] { return "char"; };
        if[id == any_id[str_value]] { return "str"; };
        if[id == any_id[cstr_value]] { return "cstr"; };
        if[id == any_id[custom_value]] { return "fmt::CustomValue"; };
        if[id == any_id[pointer_value]] { return "fmt::Pointer"; };
        return "unknown";
    };
}

func write_type[w: writer::writer, value: noescape any] return[i64!error::FormatError] {
    match w.write_str[type_name[value]] {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[error::from_core[e]]; },
    };
}

// The address form is used by NamedArg, which stores a borrowed address as an
// integer so the compiler does not mistake the argument table for an owner.
// The caller must keep the underlying value alive through the formatting call.
// unsafe: type_id and address must identify a live value with the matching representation for the entire write.
internal @unsafe func write_value_at[
    w: writer::writer,
    type_id: i64,
    address: i64,
    options: spec::FormatSpec,
] return[i64!error::FormatError] {
    @unsafe {
        expr id                                = type_id;
        expr p                                 = bitcast[address, rawptr];
        expr si8: i8                           = 0;
        expr si16: i16                         = 0;
        expr si32: i32                         = 0;
        expr si64: i64                         = 0;
        expr si128: i128                       = 0;
        expr ui8: u8                           = 0;
        expr ui16: u16                         = 0;
        expr ui32: u32                         = 0;
        expr ui64: u64                         = 0;
        expr ui128: u128                       = 0;
        expr fl: f64                           = 0.0;
        expr fl32: f32                         = 0.0;
        expr bl: bool                          = false;
        expr ch: char                          = 'a';
        expr str_value: str                    = "";
        expr cstr_value: cstr                  = "";
        expr custom_value: custom::CustomValue = custom::custom_probe[];
        expr pointer_value: pointer::Pointer   = pointer::Pointer[address = 0];

        // the common two first
        if[id == any_id[str_value]] {
            return text::write_text[w, options, deref[p, str]];
        };
        if[id == any_id[si64]] {
            return integer::write_signed[w, deref[p, i64], options];
        };
        if[id == any_id[si8]] {
            return integer::write_signed[w, deref[p, i8] as i64, options];
        };
        if[id == any_id[si16]] {
            return integer::write_signed[w, deref[p, i16] as i64, options];
        };
        if[id == any_id[si32]] {
            return integer::write_signed[w, deref[p, i32] as i64, options];
        };
        if[id == any_id[si128]] {
            return integer::write_signed128[w, deref[p, i128], options];
        };
        if[id == any_id[ui8]] {
            return integer::write_unsigned[w, deref[p, u8] as u64, options];
        };
        if[id == any_id[ui16]] {
            return integer::write_unsigned[w, deref[p, u16] as u64, options];
        };
        if[id == any_id[ui32]] {
            return integer::write_unsigned[w, deref[p, u32] as u64, options];
        };
        if[id == any_id[ui64]] {
            return integer::write_unsigned[w, deref[p, u64], options];
        };
        if[id == any_id[ui128]] {
            return integer::write_unsigned128[w, deref[p, u128], options];
        };
        if[id == any_id[fl]] {
            return write_float[w, deref[p, f64], options];
        };
        if[id == any_id[fl32]] {
            return write_float[w, deref[p, f32] as f64, options];
        };
        if[id == any_id[bl]] {
            if[options.verb[] != 0 && options.verb[] != 118 && options.verb[] != 63 && options.verb[] != 116] {
                return Err[error::FormatError.InvalidSpecifier];
            };
            return text::write_bool[w, options, deref[p, bool]];
        };
        if[id == any_id[ch]] {
            if[options.verb[] == 100 || options.verb[] == 120 || options.verb[] == 88 ||
                options.verb[] == 111 || options.verb[] == 98 || options.verb[] == 85] {
                return integer::write_unsigned[w, deref[p, u32] as u64, options];
            };
            return text::write_char[w, options, deref[p, u32] as u32];
        };
        if[id == any_id[cstr_value]] {
            if[options.verb[] == 112] {
                mut pointer_options = options;
                pointer_options.set_verb[120];
                pointer_options.set_alternate[!options.alternate[]];
                return integer::write_unsigned[w, bitcast[deref[p, rawptr], i64] as[truncate, u64], pointer_options];
            };
            return write_cstr[w, deref[p, rawptr], options];
        };
        if[id == any_id[custom_value]] {
            return deref[p, custom::CustomValue].write[w, options];
        };
        if[id == any_id[pointer_value]] {
            mut pointer_options = options;
            pointer_options.set_verb[120];
            pointer_options.set_alternate[!options.alternate[]];
            return integer::write_unsigned[
                w,
                deref[p, pointer::Pointer].raw_address[] as[truncate, u64],
                pointer_options,
            ];
        };
        return Err[error::FormatError.UnsupportedType];
    };
}

// A value as a bare `{}` writes it. The common types go straight to their
// digits or bytes; the rest take write_value_at with the default options.
func write_plain[w: writer::writer, value: noescape any] return[i64!error::FormatError] {
    @unsafe {
        expr id             = any_id[value];
        expr p              = any_at[value];
        expr si64: i64      = 0;
        expr si32: i32      = 0;
        expr ui8: u8        = 0;
        expr ui32: u32      = 0;
        expr ui64: u64      = 0;
        expr str_value: str = "";
        if[id == any_id[si64]] {
            expr v = deref[p, i64];
            return integer::write_decimal[w, integers::unsigned_abs[v], v < 0];
        };
        if[id == any_id[str_value]] {
            return error::map_core[w.write_str[deref[p, str]]];
        };
        if[id == any_id[si32]] {
            expr v = deref[p, i32] as i64;
            return integer::write_decimal[w, integers::unsigned_abs[v], v < 0];
        };
        if[id == any_id[ui8]] {
            return integer::write_decimal[w, deref[p, u8] as u64, false];
        };
        if[id == any_id[ui32]] {
            return integer::write_decimal[w, deref[p, u32] as u64, false];
        };
        if[id == any_id[ui64]] {
            return integer::write_decimal[w, deref[p, u64], false];
        };
        return write_value_at[w, id, bitcast[p, i64], spec::default_spec[]];
    };
}

// Write a value erased to `any`. The representation is the runtime's
// {type_id, address} pair; unsafe layout access stays inside this dispatcher.
func write_value[w: writer::writer, value: noescape any, options: spec::FormatSpec] return[i64!error::FormatError] {
    @unsafe {
        return write_value_at[w, any_id[value], bitcast[any_at[value], i64], options];
    };
}
