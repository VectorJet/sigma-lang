// std/fmt/integer — integer presentation and sign-aware field padding.

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[std::fmt::text];
use[std::io::writer];
use[std::core::integers];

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
