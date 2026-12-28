// std/fmt/integer — integer presentation and sign-aware field padding.

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::fmt::text];
use[std::io::writer];
use[std::core::integers];
use[std::core::memory];

const PAIRS: str = "00010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748495051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899";

// The two digits of v (below 100) at at.
// unsafe: the two bytes there must be writable, and pairs the address of PAIRS
private isolated @unsafe func put_pair[at: i64, pairs: i64, v: u64] {
    expr pair = pairs +% (v as[truncate, i64]) *% 2;
    memory::store_u8[at, memory::load_u8[pair]];
    memory::store_u8[at +% 1, memory::load_u8[pair +% 1]];
}

// The decimal digits of value, ending just before the address end (at most
// 20 bytes); the address of the first. Four digits a turn.
// unsafe: the 20 bytes before end must be writable
private isolated @unsafe func decimal_before[end: i64, value: u64] return[i64] {
    expr pairs  = bitcast[PAIRS.data, i64];
    mut at: i64 = end;
    mut x       = value;
    limit[x >= 10000] {
        expr rest = x / 10000;
        expr four = x -% rest *% 10000;
        expr high = four / 100;
        put_pair[at -% 4, pairs, high];
        put_pair[at -% 2, pairs, four -% high *% 100];
        set at = at -% 4;
        set x  = rest;
    };
    if[x >= 100] {
        expr rest = x / 100;
        set at    = at -% 2;
        put_pair[at, pairs, x -% rest *% 100];
        set x = rest;
    };
    if[x >= 10] {
        set at = at -% 2;
        put_pair[at, pairs, x];
        return at;
    };
    set at = at -% 1;
    memory::store_u8[at, (x as u8) +% 48];
    return at;
}

// how many decimal digits value has
private func decimal_count[value: u64] return[i64] {
    mut n: i64 = 1;
    mut x      = value;
    limit[x >= 10000] {
        set x = x / 10000;
        set n = n +% 4;
    };
    if[x >= 100] {
        return n +% 2 +% ((x >= 1000) as i64);
    };
    return n +% ((x >= 10) as i64);
}

// An integer as `{}` writes it: the sign, if any, and its decimal digits.
func write_decimal[w: writer::writer, value: u64, negative: bool] return[i64!error::FormatError] {
    @unsafe {
        expr place = w.room[21];
        if[place != 0] {
            expr n = decimal_count[value] +% (negative as i64);
            memory::store_u8[place, 45];
            decimal_before[place +% n, value];
            w.took[n];
            return Ok[n];
        };
        mut digits: array[u64, 3]; // words: zeroing them is three stores
        expr end = bitcast[addr[digits[0]], i64] +% 24;
        mut at   = decimal_before[end, value];
        if[negative] {
            set at = at -% 1;
            memory::store_u8[at, 45];
        };
        return error::map_core[w.write_all[at, end -% at]];
    };
}

// Format an integer as a minimum-width field. Signed values are passed as
// their unsigned magnitude plus a separate sign bit, avoiding signed-minimum
// overflow. Supported verbs: default/v/d, x/X, o and b.
func write_number[
    w: writer::writer,
    value: u64,
    negative: bool,
    options: spec::FormatSpec,
] return[i64!error::FormatError] {
    expr verb = options.verb[];
    if[verb == 113] {
        if[negative || value > 1114111 || (value >= 55296 && value <= 57343)] {
            return Err[error::FormatError.InvalidSpecifier];
        };
        return text::write_char[w, options, value as u32];
    };
    if[verb == 85] {
        mut hex_options = options;
        hex_options.set_verb[88];
        hex_options.set_alternate[false];
        hex_options.set_precision[4];
        mut total: i64 = 0;
        set total += error::map_core[w.write_str["U+"]]?;
        set total += write_number[w, value, false, hex_options]?;
        if[options.alternate[]] {
            mut debug_char = options;
            debug_char.set_verb[63];
            set total += error::map_core[w.write_byte[32]]?;
            set total += text::write_char[w, debug_char, value as u32]?;
        };
        return Ok[total];
    };
    if[verb == 99] {
        if[negative || value > 1114111 || (value >= 55296 && value <= 57343)] {
            return Err[error::FormatError.InvalidSpecifier];
        };
        return text::write_char[w, options, value as u32];
    };
    mut radix: i64 = 10;
    mut upper      = false;
    if[verb == 63 && options.debug_hex[] != 0] {
        set radix = 16;
        set upper = options.debug_hex[] == 2;
    };
    if[verb == 120] { set radix = 16; };
    if[verb == 88] { set radix = 16; set upper = true; };
    if[verb == 111] { set radix = 8; };
    if[verb == 98] { set radix = 2; };
    if[verb != 0 && verb != 63 && verb != 118 && verb != 100 && verb != 120 && verb != 88 && verb != 111 && verb != 98] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    if[radix == 10 && options.width[] < 0 && options.precision[] < 0 && options.sign[] == 0] {
        return write_decimal[w, value, negative];
    };

    // Build digits backwards in a fixed buffer; a u64 needs at most 64
    // binary digits. No allocation and no intermediate string required.
    mut digits: array[u8, 64];
    mut at: i64 = 64;
    mut x       = value;
    if[x == 0] {
        set at -= 1;
        set digits[at] = 48;
    } else {
        limit[x != 0] {
            expr rem = (x % (radix as u64)) as i64;
            mut c    = rem + 48;
            if[rem >= 10 && upper] { set c = rem + 55; };
            if[rem >= 10 && !upper] { set c = rem + 87; };
            set at -= 1;
            set digits[at] = c as u8;
            set x          = x / (radix as u64);
        };
    };

    mut digit_count = 64 - at;
    expr precision  = options.precision[];
    if[precision == 0 && value == 0] {
        set digit_count = 0;
        set at          = 64;
    };
    mut precision_zeros: i64 = 0;
    if[precision > digit_count] {
        set precision_zeros = precision - digit_count;
    };

    mut sign: i64 = 0;
    if[negative] {
        set sign = 45;
    } elif[options.sign[] == 1] {
        set sign = 43;
    } elif[options.sign[] == 2] {
        set sign = 32;
    };

    mut prefix: str = "";
    if[options.alternate[] && radix == 16 && upper] { set prefix = "0X"; };
    if[options.alternate[] && radix == 16 && !upper] { set prefix = "0x"; };
    if[options.alternate[] && radix == 8] { set prefix = "0o"; };
    if[options.alternate[] && radix == 2] { set prefix = "0b"; };

    expr content_len = ((sign != 0) as i64) + prefix.len as i64 + precision_zeros + digit_count;
    expr width       = options.width[];
    mut padding: i64 = 0;
    if[width > content_len] { set padding = width - content_len; };

    // Go's zero flag is sign-aware: the sign and radix prefix precede the
    // generated zero padding. An explicit precision takes precedence.
    mut zeroes                = precision_zeros;
    mut pad_left: i64         = 0;
    mut pad_right: i64        = 0;
    mut pad_after_prefix: i64 = 0;
    if[options.zero_pad[] && precision < 0 && options.align[] == 0] {
        set zeroes += padding;
    } elif[options.align[] == 4] {
        set pad_after_prefix = padding;
    } else {
        if[options.align[] == 1] {
            set pad_right = padding;
        } elif[options.align[] == 3] {
            set pad_left  = padding / 2;
            set pad_right = padding - pad_left;
        } else {
            set pad_left = padding;
        };
    };

    mut total: i64 = 0;
    if[pad_left > 0] { set total += text::write_fill[w, options.fill[], pad_left]?; };
    if[sign != 0] {
        set total += error::map_core[w.write_byte[sign as u8]]?;
    };
    if[prefix.len > 0] { set total += error::map_core[w.write_str[prefix]]?; };
    if[pad_after_prefix > 0] { set total += text::write_fill[w, options.fill[], pad_after_prefix]?; };
    if[zeroes > 0] { set total += error::map_core[w.repeat[48, zeroes]]?; };
    if[digit_count > 0] {
        @unsafe {
            set total += error::map_core[w.write_all[bitcast[addr[digits[at]], i64], digit_count]]?;
        };
    };
    if[pad_right > 0] { set total += text::write_fill[w, options.fill[], pad_right]?; };
    return Ok[total];
}

func write_signed[w: writer::writer, value: i64, options: spec::FormatSpec] return[i64!error::FormatError] {
    return write_number[w, integers::unsigned_abs[value], value < 0, options];
}

func write_unsigned[w: writer::writer, value: u64, options: spec::FormatSpec] return[i64!error::FormatError] {
    return write_number[w, value, false, options];
}

// 128-bit integer path. A u128 needs at most 128 binary digits; keep the
// conversion independent so the common u64 path stays compact and fast.
private func write_number128[
    w: writer::writer,
    value: u128,
    negative: bool,
    options: spec::FormatSpec,
] return[i64!error::FormatError] {
    expr verb = options.verb[];
    if[verb == 113 || verb == 99] {
        if[negative || value > 1114111 as u128 || (value >= 55296 as u128 && value <= 57343 as u128)] {
            return Err[error::FormatError.InvalidSpecifier];
        };
        return text::write_char[w, options, value as u32];
    };
    if[verb == 85] {
        mut hex_options = options;
        hex_options.set_verb[88];
        hex_options.set_alternate[false];
        hex_options.set_precision[4];
        mut total: i64 = 0;
        set total += error::map_core[w.write_str["U+"]]?;
        set total += write_number128[w, value, false, hex_options]?;
        if[options.alternate[]] {
            if[value > 1114111 as u128 || (value >= 55296 as u128 && value <= 57343 as u128)] {
                return Err[error::FormatError.InvalidSpecifier];
            };
            mut debug_char = options;
            debug_char.set_verb[63];
            set total += error::map_core[w.write_byte[32]]?;
            set total += text::write_char[w, debug_char, value as u32]?;
        };
        return Ok[total];
    };

    mut radix: i64 = 10;
    mut upper      = false;
    if[verb == 63 && options.debug_hex[] != 0] {
        set radix = 16;
        set upper = options.debug_hex[] == 2;
    };
    if[verb == 120] { set radix = 16; };
    if[verb == 88] { set radix = 16; set upper = true; };
    if[verb == 111] { set radix = 8; };
    if[verb == 98] { set radix = 2; };
    if[verb != 0 && verb != 63 && verb != 118 && verb != 100 && verb != 120 && verb != 88 && verb != 111 && verb != 98] {
        return Err[error::FormatError.InvalidSpecifier];
    };

    mut digits: array[u8, 128];
    mut at: i64 = 128;
    mut x       = value;
    if[x == 0] {
        set at -= 1;
        set digits[at] = 48;
    } else {
        limit[x != 0] {
            expr rem = (x % (radix as u128)) as i64;
            mut c    = rem + 48;
            if[rem >= 10 && upper] { set c = rem + 55; };
            if[rem >= 10 && !upper] { set c = rem + 87; };
            set at -= 1;
            set digits[at] = c as u8;
            set x          = x / (radix as u128);
        };
    };

    mut digit_count = 128 - at;
    expr precision  = options.precision[];
    if[precision == 0 && value == 0] {
        set digit_count = 0;
        set at          = 128;
    };
    mut precision_zeros: i64 = 0;
    if[precision > digit_count] { set precision_zeros = precision - digit_count; };

    mut sign: i64 = 0;
    if[negative] { set sign = 45; }
    elif[options.sign[] == 1] { set sign = 43; }
    elif[options.sign[] == 2] { set sign = 32; };
    mut prefix: str = "";
    if[options.alternate[] && radix == 16 && upper] { set prefix = "0X"; };
    if[options.alternate[] && radix == 16 && !upper] { set prefix = "0x"; };
    if[options.alternate[] && radix == 8] { set prefix = "0o"; };
    if[options.alternate[] && radix == 2] { set prefix = "0b"; };

    expr content_len = ((sign != 0) as i64) + prefix.len as i64 + precision_zeros + digit_count;
    expr width       = options.width[];
    mut padding: i64 = 0;
    if[width > content_len] { set padding = width - content_len; };
    mut zeroes                = precision_zeros;
    mut pad_left: i64         = 0;
    mut pad_right: i64        = 0;
    mut pad_after_prefix: i64 = 0;
    if[options.zero_pad[] && precision < 0 && options.align[] == 0] {
        set zeroes += padding;
    } elif[options.align[] == 4] {
        set pad_after_prefix = padding;
    } else {
        if[options.align[] == 1] { set pad_right = padding; }
        elif[options.align[] == 3] {
            set pad_left  = padding / 2;
            set pad_right = padding - pad_left;
        } else { set pad_left = padding; };
    };

    mut total: i64 = 0;
    if[pad_left > 0] { set total += text::write_fill[w, options.fill[], pad_left]?; };
    if[sign != 0] { set total += error::map_core[w.write_byte[sign as u8]]?; };
    if[prefix.len > 0] { set total += error::map_core[w.write_str[prefix]]?; };
    if[pad_after_prefix > 0] { set total += text::write_fill[w, options.fill[], pad_after_prefix]?; };
    if[zeroes > 0] { set total += error::map_core[w.repeat[48, zeroes]]?; };
    if[digit_count > 0] {
        @unsafe { set total += error::map_core[w.write_all[bitcast[addr[digits[at]], i64], digit_count]]?; };
    };
    if[pad_right > 0] { set total += text::write_fill[w, options.fill[], pad_right]?; };
    return Ok[total];
}

func write_signed128[w: writer::writer, value: i128, options: spec::FormatSpec] return[i64!error::FormatError] {
    mut magnitude: u128 = value as u128;
    expr negative       = value < 0;
    if[negative] { set magnitude = (0 as u128) - magnitude; };
    return write_number128[w, magnitude, negative, options];
}

func write_unsigned128[w: writer::writer, value: u128, options: spec::FormatSpec] return[i64!error::FormatError] {
    return write_number128[w, value, false, options];
}
