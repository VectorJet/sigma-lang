// std/fmt/spec — parsed formatting options (fill, alignment, flags, width,
// precision and presentation verb). The rest of fmt consumes this value and
// does not need to know the textual grammar.

mode[functional];

use[std::fmt::error];
use[std::core::strings];

store FormatSpec {
    mut fill_value:                 u32;
    mut align_value:                i64; // 0 default, 1 left, 2 right, 3 center
    mut sign_value:                 i64; // 0 default, 1 always-sign, 2 space-sign
    mut alternate_value:            bool;
    mut zero_value:                 bool;
    mut width_value:                i64; // -1 means unspecified
    mut precision_value:            i64; // -1 means unspecified
    mut verb_value:                 u8;  // 0 means default presentation
    mut debug_hex_value:            i64; // 0 normal, 1 lower hex, 2 upper hex
    mut byte_precision_value:       bool;
    mut width_index_value:          i64;
    mut precision_index_value:      i64;
    mut width_named_hash_value:     u64;
    mut precision_named_hash_value: u64;
    mut width_named_value:          bool;
    mut precision_named_value:      bool;

    op fill[self: FormatSpec] return[u32] { return self.fill_value; }
    op align[self: FormatSpec] return[i64] { return self.align_value; }
    op sign[self: FormatSpec] return[i64] { return self.sign_value; }
    op alternate[self: FormatSpec] return[bool] { return self.alternate_value; }
    op zero_pad[self: FormatSpec] return[bool] { return self.zero_value; }
    op width[self: FormatSpec] return[i64] { return self.width_value; }
    op precision[self: FormatSpec] return[i64] { return self.precision_value; }
    op verb[self: FormatSpec] return[u8] { return self.verb_value; }
    op debug_hex[self: FormatSpec] return[i64] { return self.debug_hex_value; }
    op byte_precision[self: FormatSpec] return[bool] { return self.byte_precision_value; }
    op width_index[self: FormatSpec] return[i64] { return self.width_index_value; }
    op precision_index[self: FormatSpec] return[i64] { return self.precision_index_value; }
    op width_named_hash[self: FormatSpec] return[u64] { return self.width_named_hash_value; }
    op precision_named_hash[self: FormatSpec] return[u64] { return self.precision_named_hash_value; }
    op width_is_named[self: FormatSpec] return[bool] { return self.width_named_value; }
    op precision_is_named[self: FormatSpec] return[bool] { return self.precision_named_value; }

    op set_width[self: FormatSpec, value: i64] { set self.width_value = value; }
    op set_precision[self: FormatSpec, value: i64] { set self.precision_value = value; }
    op set_align[self: FormatSpec, value: i64] { set self.align_value = value; }
    op set_sign[self: FormatSpec, value: i64] { set self.sign_value = value; }
    op disable_zero_pad[self: FormatSpec] { set self.zero_value = false; }
    op set_zero_pad[self: FormatSpec, value: bool] { set self.zero_value = value; }
    op set_verb[self: FormatSpec, value: u8] { set self.verb_value = value; }
    op set_alternate[self: FormatSpec, value: bool] { set self.alternate_value = value; }
    op set_byte_precision[self: FormatSpec, value: bool] { set self.byte_precision_value = value; }
}

func default_spec[] return[FormatSpec] {
    return FormatSpec[
        fill_value = 32,
        align_value = 0,
        sign_value = 0,
        alternate_value = false,
        zero_value = false,
        width_value = 0 - 1,
        precision_value = 0 - 1,
        verb_value = 0,
        debug_hex_value = 0,
        byte_precision_value = false,
        width_index_value = 0 - 1,
        precision_index_value = 0 - 1,
        width_named_hash_value = 0,
        precision_named_hash_value = 0,
        width_named_value = false,
        precision_named_value = false,
    ];
}

// Rust-style Debug presentation, used by `{:?}` and the debug builders.
func debug_spec[] return[FormatSpec] {
    mut out            = default_spec[];
    set out.verb_value = 63;
    return out;
}

private func is_align[c: u8] return[bool] {
    return c == 60 || c == 62 || c == 94 || c == 61;
}

private func align_value[c: u8] return[i64] {
    if[c == 60] { return 1; };
    if[c == 62] { return 2; };
    if[c == 94] { return 3; };
    if[c == 61] { return 4; };
    return 0;
}

private func is_digit[c: u8] return[bool] {
    return c >= 48 && c <= 57;
}

private func is_ident_start[c: u8] return[bool] {
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
}

private func is_ident_continue[c: u8] return[bool] {
    return is_ident_start[c] || is_digit[c];
}

private func fill_bytes[body: str, at: i64] return[i64] {
    expr lead = body[at] as u8;
    if[lead < 128] { return 1; };
    if[(lead & 224) == 192] { return 2; };
    if[(lead & 240) == 224] { return 3; };
    if[(lead & 248) == 240] { return 4; };
    return 0;
}

private func fill_scalar[body: str, at: i64, count: i64] return[u32] {
    expr lead = body[at] as u8;
    if[count == 1] { return lead as u32; };
    mut scalar: u32 = 0;
    if[count == 2] {
        set scalar = (lead & 31) as u32;
        set scalar = (scalar << 6) | ((body[at + 1] as u32) & 63);
    } elif[count == 3] {
        set scalar = (lead & 15) as u32;
        set scalar = (scalar << 6) | ((body[at + 1] as u32) & 63);
        set scalar = (scalar << 6) | ((body[at + 2] as u32) & 63);
    } else {
        set scalar = (lead & 7) as u32;
        set scalar = (scalar << 6) | ((body[at + 1] as u32) & 63);
        set scalar = (scalar << 6) | ((body[at + 2] as u32) & 63);
        set scalar = (scalar << 6) | ((body[at + 3] as u32) & 63);
    };
    return scalar;
}

private func valid_verb[c: u8] return[bool] {
    return c == 118 || c == 63 || c == 100 || c == 120 || c == 88 ||
        c == 111 || c == 98 || c == 102 || c == 101 || c == 69 ||
        c == 103 || c == 71 || c == 115 || c == 99 || c == 112 || c == 116 || c == 113 || c == 84 || c == 85;
}

/*
 * Parse the content following `:` in a Rust-shaped replacement field.
 *
 *   [[fill]align][sign][#][0][width][.precision][type]
 *
 * Alignment is <, > or ^. Sign is + or space. A leading '-' is accepted as
 * Go-style left alignment. Width and precision are bounded to 1,000,000 to
 * prevent pathological padding requests.
 */
func parse[body: str] return[FormatSpec!error::FormatError] {
    mut out      = default_spec[];
    mut pos: i64 = 0;
    expr len     = body.len as i64;

    // Optional Unicode scalar fill + alignment (e.g. `0>8` or `·^12`).
    if[pos < len] {
        expr count = fill_bytes[body, pos];
        if[count == 0 || pos + count >= len] {
            if[count == 0] { return Err[error::FormatError.InvalidSpecifier]; };
        } elif[is_align[body[pos + count] as u8]] {
            if[count > 1] {
                mut k: i64 = 1;
                limit[k < count][k += 1] {
                    if[(body[pos + k] as u8 & 192) != 128] {
                        return Err[error::FormatError.InvalidSpecifier];
                    };
                };
                expr scalar = fill_scalar[body, pos, count];
                if[(count == 2 && scalar < 128) || (count == 3 && scalar < 2048) ||
                    (count == 4 && scalar < 65536) || scalar > 1114111 ||
                    (scalar >= 55296 && scalar <= 57343)] {
                    return Err[error::FormatError.InvalidSpecifier];
                };
                set out.fill_value = scalar;
            } else {
                set out.fill_value = body[pos] as u32;
            };
            set out.align_value = align_value[body[pos + count] as u8];
            set pos += count + 1;
        } elif[pos < len && is_align[body[pos] as u8]] {
            set out.align_value = align_value[body[pos] as u8];
            set pos += 1;
        };
    } elif[pos < len && is_align[body[pos] as u8]] {
        set out.align_value = align_value[body[pos] as u8];
        set pos += 1;
    };

    if[pos < len && body[pos] == 43] {
        set out.sign_value = 1;
        set pos += 1;
    } elif[pos < len && body[pos] == 32] {
        set out.sign_value = 2;
        set pos += 1;
    } elif[pos < len && body[pos] == 45] {
        set out.align_value = 1;
        set pos += 1;
    };

    if[pos < len && body[pos] == 35] {
        set out.alternate_value = true;
        set pos += 1;
    };
    if[pos < len && body[pos] == 48] {
        set out.zero_value = true;
        set pos += 1;
    };

    // Minimum field width. `*` consumes the next positional argument at
    // render time (the Go-style dynamic width extension).
    if[pos < len && body[pos] == 42] {
        set out.width_value = 0 - 2;
        set pos += 1;
    } else {
        mut width: i64 = 0;
        mut have_width = false;
        limit[pos < len && is_digit[body[pos] as u8]][pos += 1] {
            set have_width = true;
            if[width > 100000] {
                return Err[error::FormatError.LimitExceeded];
            };
            set width = width * 10 + ((body[pos] - 48) as i64);
        };
        if[have_width] {
            if[pos < len && body[pos] == 36] {
                set out.width_value       = 0 - 2;
                set out.width_index_value = width;
                set pos += 1;
            } else {
                if[width > 1000000] {
                    return Err[error::FormatError.LimitExceeded];
                };
                set out.width_value = width;
            };
        } elif[pos < len && is_ident_start[body[pos] as u8]] {
            mut start = pos;
            limit[pos < len && is_ident_continue[body[pos] as u8]][pos += 1] {};
            if[pos < len && body[pos] == 36] {
                set out.width_value            = 0 - 2;
                set out.width_named_hash_value = strings::hash[body[start until pos]];
                set out.width_named_value      = true;
                set pos += 1;
            } else {
                set pos = start;
            };
        };
    };

    // Precision. Unlike printf, `.N` is required to contain at least one digit.
    if[pos < len && body[pos] == 46] {
        set pos += 1;
        if[pos < len && body[pos] == 42] {
            set out.precision_value = 0 - 2;
            set pos += 1;
        } else {
            mut precision: i64 = 0;
            mut have_precision = false;
            limit[pos < len && is_digit[body[pos] as u8]][pos += 1] {
                set have_precision = true;
                if[precision > 100000] {
                    return Err[error::FormatError.LimitExceeded];
                };
                set precision = precision * 10 + ((body[pos] - 48) as i64);
            };
            if[!have_precision] {
                if[pos >= len || !is_ident_start[body[pos] as u8]] {
                    return Err[error::FormatError.InvalidSpecifier];
                };
                mut start = pos;
                limit[pos < len && is_ident_continue[body[pos] as u8]][pos += 1] {};
                if[pos >= len || body[pos] != 36] {
                    return Err[error::FormatError.InvalidSpecifier];
                };
                set out.precision_value            = 0 - 2;
                set out.precision_named_hash_value = strings::hash[body[start until pos]];
                set out.precision_named_value      = true;
                set pos += 1;
            } elif[pos < len && body[pos] == 36] {
                set out.precision_value       = 0 - 2;
                set out.precision_index_value = precision;
                set pos += 1;
            } else {
                if[precision > 1000000] {
                    return Err[error::FormatError.LimitExceeded];
                };
                set out.precision_value = precision;
            };
        };
    };

    if[pos + 1 < len && (body[pos] == 120 || body[pos] == 88) && body[pos + 1] == 63] {
        if[body[pos] == 120] { set out.debug_hex_value = 1; } else { set out.debug_hex_value = 2; };
        set out.verb_value = 63;
        set pos += 2;
    } elif[pos < len] {
        if[!valid_verb[body[pos] as u8]] {
            return Err[error::FormatError.InvalidSpecifier];
        };
        set out.verb_value = body[pos] as u8;
        set pos += 1;
    };

    if[pos != len] {
        return Err[error::FormatError.InvalidSpecifier];
    };
    return Ok[out];
}
