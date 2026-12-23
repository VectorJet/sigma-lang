// std/fmt/text — string, character, boolean and Debug-style text formatting.

mode[functional];

use[std::fmt::error];
use[std::fmt::spec];
use[utf8_len, utf8_prefix_bytes from std::fmt::view];
use[std::io::writer];
use[std::core::bytes];
use[std::core::memory];

// Emit a Unicode fill scalar `count` times. Width is measured in scalars;
// each scalar may occupy one to four UTF-8 bytes.
func write_fill[w: writer::writer, scalar: u32, count: i64] return[i64!error::FormatError] {
    if[count <= 0] { return Ok[0]; };
    if[scalar > 1114111 || (scalar >= 55296 && scalar <= 57343)] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    mut bytes: array[u8, 4];
    mut n: i64 = 1;
    if[scalar < 128] {
        set bytes[0] = scalar as u8;
    } elif[scalar < 2048] {
        set bytes[0] = ((scalar >> 6) | 192) as u8;
        set bytes[1] = ((scalar & 63) | 128) as u8;
        set n        = 2;
    } elif[scalar < 65536] {
        set bytes[0] = ((scalar >> 12) | 224) as u8;
        set bytes[1] = (((scalar >> 6) & 63) | 128) as u8;
        set bytes[2] = ((scalar & 63) | 128) as u8;
        set n        = 3;
    } else {
        set bytes[0] = ((scalar >> 18) | 240) as u8;
        set bytes[1] = (((scalar >> 12) & 63) | 128) as u8;
        set bytes[2] = (((scalar >> 6) & 63) | 128) as u8;
        set bytes[3] = ((scalar & 63) | 128) as u8;
        set n        = 4;
    };
    mut total: i64 = 0;
    mut i: i64     = 0;
    limit[i < count][i += 1] {
        @unsafe {
            set total += error::map_core[w.write_all[bitcast[addr[bytes[0]], i64], n]]?;
        };
    };
    return Ok[total];
}

private func padding[w: writer::writer, options: spec::FormatSpec, count: i64] return[i64!error::FormatError] {
    if[count <= 0] { return Ok[0]; };
    return write_fill[w, options.fill[], count];
}

private func write_raw_field[w: writer::writer, options: spec::FormatSpec, text: str] return[i64!error::FormatError] {
    if[options.align[] == 4] { return Err[error::FormatError.InvalidSpecifier]; };
    if[options.width[] <= 0 && options.precision[] < 0] {
        return error::map_core[w.write_str[text]];
    };
    expr full_chars = utf8_len[text];
    mut used_bytes  = text.len as i64;
    mut used_chars  = full_chars;
    expr precision  = options.precision[];
    if[precision >= 0] {
        if[options.byte_precision[]] {
            if[precision < used_bytes] { set used_bytes = precision; };
            expr clipped   = text[0 until used_bytes];
            set used_chars = utf8_len[clipped];
        } elif[precision < used_chars] {
            set used_chars = precision;
            set used_bytes = utf8_prefix_bytes[text, precision];
        };
    };
    expr width = options.width[];
    mut pad    = 0;
    if[width > used_chars] { set pad = width - used_chars; };
    mut left: i64  = 0;
    mut right: i64 = 0;
    if[options.align[] == 2] {
        set left = pad;
    } elif[options.align[] == 3] {
        set left  = pad / 2;
        set right = pad - left;
    } else {
        // Text defaults to left alignment, as in Rust's Display.
        set right = pad;
    };
    mut total: i64 = 0;
    set total += padding[w, options, left]?;
    if[used_bytes > 0] {
        set total += error::map_core[w.write_str[text[0 until used_bytes]]]?;
    };
    set total += padding[w, options, right]?;
    return Ok[total];
}

private func escape_width[text: str, bytes: i64, quote: u8] return[i64] {
    mut width: i64 = 2; // opening and closing quotes
    mut i: i64     = 0;
    limit[i < bytes][i += 1] {
        expr c = text[i] as u8;
        if[c == quote || c == 92 || c == 10 || c == 13 || c == 9 || c < 32 || c == 127] {
            if[c == 10 || c == 13 || c == 9 || c == 0] {
                set width += 2;
            } elif[c < 32 || c == 127] {
                set width += 4;
            } else {
                set width += 2;
            };
        } elif[(c & 192) != 128] {
            set width += 1;
        };
    };
    return width;
}

private func write_escape[w: writer::writer, c: u8, quote: u8] return[i64!error::FormatError] {
    if[c == quote] {
        expr slash = error::map_core[w.write_byte[92]]?;
        return Ok[slash + error::map_core[w.write_byte[quote]]?];
    };
    if[c == 92] { return error::map_core[w.write_str["\\\\"]]; };
    if[c == 10] { return error::map_core[w.write_str["\\n"]]; };
    if[c == 13] { return error::map_core[w.write_str["\\r"]]; };
    if[c == 9] { return error::map_core[w.write_str["\\t"]]; };
    if[c == 0] { return error::map_core[w.write_str["\\0"]]; };
    if[c < 32 || c == 127] {
        expr hi               = c >> 4;
        expr lo               = c & 15;
        mut esc: array[u8, 4] = [92, 120, 48, 48];
        if[hi < 10] { set esc[2] = (hi + 48) as u8; } else { set esc[2] = (hi + 87) as u8; };
        if[lo < 10] { set esc[3] = (lo + 48) as u8; } else { set esc[3] = (lo + 87) as u8; };
        @unsafe {
            return error::map_core[w.write_all[bitcast[addr[esc[0]], i64], 4]];
        };
    };
    return error::map_core[w.write_byte[c]];
}

private func write_quoted[
    w: writer::writer,
    options: spec::FormatSpec,
    text: str,
    quote: u8,
] return[i64!error::FormatError] {
    if[options.align[] == 4] { return Err[error::FormatError.InvalidSpecifier]; };
    mut used_bytes = text.len as i64;
    if[options.precision[] >= 0] {
        expr chars = utf8_len[text];
        if[options.byte_precision[]] {
            if[options.precision[] < used_bytes] { set used_bytes = options.precision[]; };
        } elif[options.precision[] < chars] {
            set used_bytes = utf8_prefix_bytes[text, options.precision[]];
        };
    };
    expr width   = options.width[];
    mut pad: i64 = 0;
    if[width > 0] {
        expr content_width = escape_width[text, used_bytes, quote];
        if[width > content_width] { set pad = width - content_width; };
    };
    mut left: i64  = 0;
    mut right: i64 = 0;
    if[options.align[] == 2] {
        set left = pad;
    } elif[options.align[] == 3] {
        set left  = pad / 2;
        set right = pad - left;
    } else {
        set right = pad;
    };

    mut total: i64 = 0;
    set total += padding[w, options, left]?;
    mut i: i64   = 0;
    mut run: i64 = 0;
    @unsafe {
        // a memory sink takes the quote and all up to the first escape as it
        // is; most strings have none
        expr place = w.room[used_bytes +% 2];
        if[place != 0] {
            memory::store_u8[place, quote];
            set i   = bytes::copy_until_escaped[place +% 1, bitcast[text.data, i64], used_bytes, quote];
            set run = i;
            if[i == used_bytes] {
                memory::store_u8[place +% 1 +% i, quote];
                w.took[i +% 2];
                return Ok[total + i + 2 + padding[w, options, right]?];
            };
            w.took[i +% 1];
            set total += i + 1;
        } else {
            set total += error::map_core[w.write_byte[quote]]?;
        };
    };
    limit[i < used_bytes][i += 1] {
        expr c = text[i] as u8;
        if[c < 32 || c == quote || c == 92 || c == 127] {
            if[i > run] {
                set total += error::map_core[w.write_str[text[run until i]]]?;
            };
            set total += write_escape[w, c, quote]?;
            set run = i + 1;
        };
    };
    if[used_bytes > run] {
        set total += error::map_core[w.write_str[text[run until used_bytes]]]?;
    };
    set total += error::map_core[w.write_byte[quote]]?;
    set total += padding[w, options, right]?;
    return Ok[total];
}

// Render an already-converted numeric body with sign and numeric alignment.
// Integer types use fmt::integer directly; this path is for floating-point
// values whose decimal conversion is supplied by std::io::format.
func write_numeric_text[
    w: writer::writer,
    options: spec::FormatSpec,
    text: str,
    negative: bool,
] return[i64!error::FormatError] {
    if[options.verb[] != 0 && options.verb[] != 118 && options.verb[] != 102 && options.verb[] != 103] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    if[options.alternate[]] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    mut sign: i64 = 0;
    if[negative] {
        set sign = 45;
    } elif[options.sign[] == 1] {
        set sign = 43;
    } elif[options.sign[] == 2] {
        set sign = 32;
    };
    expr chars   = utf8_len[text];
    expr width   = options.width[];
    mut pad: i64 = 0;
    if[width > chars + ((sign != 0) as i64)] {
        set pad = width - chars - ((sign != 0) as i64);
    };
    mut left: i64   = 0;
    mut right: i64  = 0;
    mut zeroes: i64 = 0;
    if[options.zero_pad[] && options.align[] == 0 && options.precision[] < 0] {
        set zeroes = pad;
    } elif[options.align[] == 1] {
        set right = pad;
    } elif[options.align[] == 3] {
        set left  = pad / 2;
        set right = pad - left;
    } else {
        set left = pad;
    };
    mut total: i64 = 0;
    set total += padding[w, options, left]?;
    if[sign != 0] { set total += error::map_core[w.write_byte[sign as u8]]?; };
    if[zeroes > 0] { set total += error::map_core[w.repeat[48, zeroes]]?; };
    set total += error::map_core[w.write_str[text]]?;
    set total += padding[w, options, right]?;
    return Ok[total];
}

private func hex_digit[value: i64, upper: bool] return[u8] {
    if[value < 10] { return (value + 48) as u8; };
    if[upper] { return (value + 55) as u8; };
    return (value + 87) as u8;
}

// Go-style string byte formatting: each UTF-8 byte becomes two hexadecimal
// digits. Precision limits source bytes; width is measured in output digits.
private @unsafe func write_hex_text[
    w: writer::writer,
    options: spec::FormatSpec,
    text: str,
] return[i64!error::FormatError] {
    if[options.sign[] != 0] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    expr upper     = options.verb[] == 88;
    mut byte_count = text.len as i64;
    if[options.precision[] >= 0 && options.precision[] < byte_count] {
        set byte_count = options.precision[];
    };
    mut prefix: str = "";
    if[options.alternate[] && upper] { set prefix = "0X"; };
    if[options.alternate[] && !upper] { set prefix = "0x"; };
    expr content_len = byte_count * 2 + prefix.len as i64;
    expr width       = options.width[];
    mut pad: i64     = 0;
    if[width > content_len] { set pad = width - content_len; };
    mut fill_char: u32 = options.fill[];
    if[options.zero_pad[]] { set fill_char = 48; };
    mut left: i64   = 0;
    mut right: i64  = 0;
    mut zeroes: i64 = 0;
    if[options.zero_pad[] && options.align[] == 0] {
        set zeroes = pad;
    } elif[options.align[] == 1] {
        set right = pad;
    } elif[options.align[] == 3] {
        set left  = pad / 2;
        set right = pad - left;
    } else {
        set left = pad;
    };

    mut total: i64 = 0;
    if[left > 0] { set total += write_fill[w, fill_char, left]?; };
    if[prefix.len > 0] { set total += error::map_core[w.write_str[prefix]]?; };
    if[zeroes > 0] { set total += error::map_core[w.repeat[48, zeroes]]?; };

    mut out: array[u8, 128];
    mut used: i64 = 0;
    mut i: i64    = 0;
    limit[i < byte_count][i += 1] {
        expr octet        = text[i] as i64;
        set out[used]     = hex_digit[octet >> 4, upper];
        set out[used + 1] = hex_digit[octet & 15, upper];
        set used += 2;
        if[used == 128] {
            set total += error::map_core[w.write_all[bitcast[addr[out[0]], i64], used]]?;
            set used = 0;
        };
    };
    if[used > 0] {
        set total += error::map_core[w.write_all[bitcast[addr[out[0]], i64], used]]?;
    };
    if[right > 0] { set total += write_fill[w, fill_char, right]?; };
    return Ok[total];
}

func write_text[w: writer::writer, options: spec::FormatSpec, text: str] return[i64!error::FormatError] {
    if[options.verb[] == 120 || options.verb[] == 88] {
        @unsafe {
            return write_hex_text[w, options, text];
        };
    };
    if[options.sign[] != 0 || options.zero_pad[]] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    if[options.verb[] == 63 || options.verb[] == 113 || (options.verb[] == 118 && options.alternate[])] {
        return write_quoted[w, options, text, 34];
    };
    if[options.verb[] == 0 || options.verb[] == 118 || options.verb[] == 115] {
        return write_raw_field[w, options, text];
    };
    return Err[error::FormatError.InvalidSpecifier];
}

func write_bool[w: writer::writer, options: spec::FormatSpec, value: bool] return[i64!error::FormatError] {
    if[options.sign[] != 0 || options.zero_pad[]] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    if[options.verb[] != 0 && options.verb[] != 118 && options.verb[] != 63 && options.verb[] != 116] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    if[value] {
        return write_raw_field[w, options, "true"];
    };
    return write_raw_field[w, options, "false"];
}

func write_char[w: writer::writer, options: spec::FormatSpec, value: u32] return[i64!error::FormatError] {
    if[options.sign[] != 0 || options.zero_pad[]] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    if[value > 1114111 || (value >= 55296 && value <= 57343)] {
        return Err[error::FormatError.InvalidFormat];
    };
    mut bytes: array[u8, 4];
    mut n: i64 = 1;
    if[value < 128] {
        set bytes[0] = value as u8;
    } elif[value < 2048] {
        set bytes[0] = ((value >> 6) | 192) as u8;
        set bytes[1] = ((value & 63) | 128) as u8;
        set n        = 2;
    } elif[value < 65536] {
        set bytes[0] = ((value >> 12) | 224) as u8;
        set bytes[1] = (((value >> 6) & 63) | 128) as u8;
        set bytes[2] = ((value & 63) | 128) as u8;
        set n        = 3;
    } else {
        set bytes[0] = ((value >> 18) | 240) as u8;
        set bytes[1] = (((value >> 12) & 63) | 128) as u8;
        set bytes[2] = (((value >> 6) & 63) | 128) as u8;
        set bytes[3] = ((value & 63) | 128) as u8;
        set n        = 4;
    };
    @unsafe {
        expr text = view[bitcast[addr[bytes[0]], ptr[u8]], n] as str;
        if[options.verb[] == 63 || options.verb[] == 113 || (options.verb[] == 118 && options.alternate[])] {
            return write_quoted[w, options, text, 39];
        };
        if[options.verb[] != 0 && options.verb[] != 118 && options.verb[] != 99] {
            return Err[error::FormatError.InvalidSpecifier];
        };
        return write_raw_field[w, options, text];
    };
}
