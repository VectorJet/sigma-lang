/*
 * std/encoding/toml — TOML 1.0 into a document tree.
 *
 *   mut d = document::document_new[a];
 *   match toml::parse[d, text] {
 *       Ok[root] => { d.text_of[d.path[root, "owner.name"]] ... },
 *       Err[e] => { document::describe[d.err_code] at d.err_offset },
 *   };
 *
 * The root is a TABLE. Tables and inline tables are TABLE nodes, arrays and
 * arrays of tables are ARRAY nodes; integers (decimal, 0x, 0o, 0b) are INT,
 * floats (including inf and nan) FLOAT, and offset / local date-times,
 * dates and times are DATETIME nodes holding their validated source text.
 * Every rule of the specification that makes a document invalid is
 * enforced (redefinition, dotted-key extension of closed tables, inline
 * table immutability, control characters, ranges of dates and times).
 * Checked with toml-lang/toml-test (build/external/formats/toml-test).
 */

mode[functional];

use[std::core::strings];
use[std::alloc::allocator];
use[vector_new from std::collections::vector];
use[std::collections::vector];
use[std::core::errors];
use[std::io::writer];
use[std::encoding::document];
use[std::encoding::json];

// table flags (document node flags)
const F_EXPLICIT: i64 = 1; // defined by a [header]
const F_DOTTED: i64   = 2; // created by a dotted key
const F_FROZEN: i64   = 4; // an inline table or a static array: closed
const F_AOT: i64      = 8; // an array of tables built by [[headers]]

const NONE: i64 = 0 - 1;

// parsing state: the table key/value pairs land in, and the segments
// (pool offset, length) of the key being parsed
store state {
    mut table: i64;
    mut segs:  vector::vector[i64];
}

private func is_bare[c: u8] return[bool] {
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c == 45;
}

private func is_digit[c: u8] return[bool] {
    return c >= 48 && c <= 57;
}

// spaces and tabs
private func skip_blank[src: str, c: document::cursor] {
    expr n = src.len as i64;
    limit[c.pos < n && (src[c.pos] == 32 || src[c.pos] == 9)][c.pos += 1] {};
}

// a comment from '#' to the end of the line (not consuming the newline)
private func skip_comment[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.pos >= n || src[c.pos] != 35] {
        return Ok[0];
    };
    limit[c.pos < n && src[c.pos] != 10] {
        expr ch = src[c.pos];
        if[ch == 13] {
            if[c.pos + 1 < n && src[c.pos + 1] == 10] {
                return Ok[0];
            };
            return d.fail[document::E_CONTROL, c.pos];
        };
        if[(ch < 32 && ch != 9) || ch == 127] {
            return d.fail[document::E_CONTROL, c.pos];
        };
        if[ch >= 128] {
            expr k = document::utf8_len_at[src, c.pos];
            if[k == 0] {
                return d.fail[document::E_UTF8, c.pos];
            };
            set c.pos += k;
        } else {
            set c.pos += 1;
        };
    };
    return Ok[0];
}

// a newline (LF or CRLF) at the cursor? consumes it
private func newline[src: str, c: document::cursor] return[bool] {
    expr n = src.len as i64;
    if[c.pos < n && src[c.pos] == 10] {
        set c.pos += 1;
        return true;
    };
    if[c.pos + 1 < n && src[c.pos] == 13 && src[c.pos + 1] == 10] {
        set c.pos += 2;
        return true;
    };
    return false;
}

// blanks, comments and newlines (inside arrays)
private func skip_ws_nl[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    limit {
        skip_blank[src, c];
        skip_comment[d, src, c]?;
        if[!newline[src, c]] {
            return Ok[0];
        };
    };
    return Ok[0];
}

// ---- strings ---------------------------------------------------------------------------------

// copy one source character (validating UTF-8 and control characters)
private func copy_char[
    d: inout document::document,
    src: str,
    c: document::cursor,
    multiline: bool,
] return[i64!document::FormatError] {
    expr n  = src.len as i64;
    expr ch = src[c.pos];
    if[ch == 10 && multiline] {
        d.push_byte[10]?;
        set c.pos += 1;
        return Ok[0];
    };
    if[ch == 13 && multiline && c.pos + 1 < n && src[c.pos + 1] == 10] {
        d.push_byte[10]?;
        set c.pos += 2;
        return Ok[0];
    };
    if[(ch < 32 && ch != 9) || ch == 127] {
        return d.fail[document::E_CONTROL, c.pos];
    };
    if[ch < 128] {
        d.push_byte[ch]?;
        set c.pos += 1;
        return Ok[0];
    };
    expr k = document::utf8_len_at[src, c.pos];
    if[k == 0] {
        return d.fail[document::E_UTF8, c.pos];
    };
    over[j = 0 until k] {
        d.push_byte[src[c.pos + j]]?;
    };
    set c.pos += k;
    return Ok[0];
}

private func escape[d: inout document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.pos + 1 >= n] {
        return d.fail[document::E_END, c.pos];
    };
    expr e  = src[c.pos + 1];
    expr at = c.pos;
    set c.pos += 2;
    if[e == 98] { return d.push_byte[8]; };
    if[e == 116] { return d.push_byte[9]; };
    if[e == 110] { return d.push_byte[10]; };
    if[e == 102] { return d.push_byte[12]; };
    if[e == 114] { return d.push_byte[13]; };
    if[e == 34] { return d.push_byte[34]; };
    if[e == 92] { return d.push_byte[92]; };
    if[e == 117 || e == 85] {
        mut k: i64 = 4;
        if[e == 85] {
            set k = 8;
        };
        expr cp = document::hex_run[src, c.pos, k];
        if[cp < 0] {
            return d.fail[document::E_ESCAPE, at];
        };
        set c.pos += k;
        if[!(d.push_utf8[cp]?)] {
            return d.fail[document::E_ESCAPE, at];
        };
        return Ok[0];
    };
    return d.fail[document::E_ESCAPE, at];
}

// a string of any of the four kinds at the cursor (which is on a quote);
// the pool offset of its bytes (length = mark - offset)
private func string_any[
    d: inout document::document,
    src: str,
    c: document::cursor,
    allow_multi: bool,
] return[i64!document::FormatError] {
    expr n       = src.len as i64;
    expr q       = src[c.pos];
    expr literal = q == 39;
    expr start   = d.mark[];
    expr open_at = c.pos;
    if[allow_multi && c.pos + 2 < n && src[c.pos + 1] == q && src[c.pos + 2] == q] {
        set c.pos += 3;
        // a newline right after the opening delimiter is trimmed
        newline[src, c];
        limit {
            if[c.pos >= n] {
                return d.fail[document::E_UNCLOSED, open_at];
            };
            expr ch = src[c.pos];
            if[ch == q && c.pos + 2 < n && src[c.pos + 1] == q && src[c.pos + 2] == q] {
                // up to two more quotes may belong to the content
                mut extra: i64 = 0;
                limit[extra < 2 && c.pos + 3 + extra < n && src[c.pos + 3 + extra] == q][extra += 1] {};
                over[j = 0 until extra] {
                    d.push_byte[q]?;
                };
                set c.pos += 3 + extra;
                return Ok[start];
            };
            if[ch == 92 && !literal] {
                // line-ending backslash: drop it, the newline and following whitespace
                mut p = c.pos + 1;
                limit[p < n && (src[p] == 32 || src[p] == 9)][p += 1] {};
                if[p < n && (src[p] == 10 || (src[p] == 13 && p + 1 < n && src[p + 1] == 10))] {
                    set c.pos = p;
                    limit[c.pos < n && (src[c.pos] == 32 || src[c.pos] == 9 || src[c.pos] == 10 || (src[c.pos] == 13 && c.pos + 1 < n && src[c.pos + 1] == 10))][c.pos += 1] {};
                } else {
                    escape[d, src, c]?;
                };
            } else {
                copy_char[d, src, c, true]?;
            };
        };
    };
    set c.pos += 1;
    limit {
        if[c.pos >= n || src[c.pos] == 10 || src[c.pos] == 13] {
            return d.fail[document::E_UNCLOSED, open_at];
        };
        expr ch = src[c.pos];
        if[ch == q] {
            set c.pos += 1;
            return Ok[start];
        };
        if[ch == 92 && !literal] {
            escape[d, src, c]?;
        } else {
            copy_char[d, src, c, false]?;
        };
    };
    return Ok[start];
}

// ---- keys ------------------------------------------------------------------------------------

// a dotted key into st.segs as (offset, length) pairs
private func key[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    st.segs.clear[];
    limit {
        skip_blank[src, c];
        if[c.pos >= n] {
            return d.fail[document::E_END, c.pos];
        };
        expr ch = src[c.pos];
        if[ch == 34 || ch == 39] {
            expr off = string_any[d, src, c, false]?;
            match st.segs.push[off] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, c.pos]; }, };
            match st.segs.push[d.mark[] - off] { Ok[x] => {}, Err[e] => { return d.fail[
                document::E_MEMORY,
                c.pos,
            ]; }, };
        } else if[is_bare[ch]] {
            expr off = d.mark[];
            limit[c.pos < n && is_bare[src[c.pos]]][c.pos += 1] {
                d.push_byte[src[c.pos]]?;
            };
            match st.segs.push[off] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, c.pos]; }, };
            match st.segs.push[d.mark[] - off] { Ok[x] => {}, Err[e] => { return d.fail[
                document::E_MEMORY,
                c.pos,
            ]; }, };
        } else {
            return d.fail[document::E_KEY, c.pos];
        };
        skip_blank[src, c];
        if[c.pos >= n || src[c.pos] != 46] {
            return Ok[st.segs.count[] / 2];
        };
        set c.pos += 1;
    };
    return Ok[0];
}

private func seg_str[d: document::document, st: state, i: i64] return[str from d] {
    return d.pool_str[st.segs.get[i * 2], st.segs.get[i * 2 + 1]];
}

// the child of table t under key segment i of st, or NONE
private func child[d: document::document, st: state, t: i64, i: i64] return[i64] {
    return d.get[t, seg_str[d, st, i]];
}

private func new_table[
    d: document::document,
    st: state,
    parent: i64,
    i: i64,
    flags: i64,
] return[i64!document::FormatError] {
    expr t = d.add_table[]?;
    d.set_flags[t, flags];
    d.append_keyed[parent, st.segs.get[i * 2], st.segs.get[i * 2 + 1], t];
    return Ok[t];
}

// ---- values ----------------------------------------------------------------------------------

private func digits_ok[s: str, radix: i64] return[bool] {
    // digits with single underscores strictly between them
    if[s.len == 0 || s[0] == 95 || s[s.len - 1] == 95] {
        return false;
    };
    over[i = 0 until s.len] {
        expr ch = s[i];
        if[ch == 95] {
            if[s[i + 1] == 95] {
                return false;
            };
        } else {
            expr h = document::hex_value[ch];
            if[h < 0 || h >= radix] {
                return false;
            };
        };
    };
    return true;
}

// -1 when the number is more than an i64 holds
private func radix_int[s: str, radix: i64] return[i64] {
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        if[s[i] != 95] {
            expr digit = document::hex_value[s[i]] as i64;
            if[v > (0x7fffffffffffffff - digit) / radix] { return -1; };
            set v = v * radix + digit;
        };
    };
    return v;
}

private func two[s: str, i: i64] return[i64] {
    if[i + 2 > s.len as i64 || !is_digit[s[i]] || !is_digit[s[i + 1]]] {
        return NONE;
    };
    return ((s[i] - 48) as i64) * 10 + (s[i + 1] - 48) as i64;
}

private func days_in[y: i64, m: i64] return[i64] {
    if[m == 2] {
        if[(y % 4 == 0 && y % 100 != 0) || y % 400 == 0] {
            return 29;
        };
        return 28;
    };
    if[m == 4 || m == 6 || m == 9 || m == 11] {
        return 30;
    };
    return 31;
}

// YYYY-MM-DD at s[i]; true when valid
private func date_ok[s: str, i: i64] return[bool] {
    if[i + 10 > s.len as i64 || s[i + 4] != 45 || s[i + 7] != 45] {
        return false;
    };
    expr y1 = two[s, i];
    expr y2 = two[s, i + 2];
    expr m  = two[s, i + 5];
    expr dd = two[s, i + 8];
    if[y1 < 0 || y2 < 0 || m < 1 || m > 12 || dd < 1] {
        return false;
    };
    return dd <= days_in[y1 * 100 + y2, m];
}

// HH:MM:SS[.frac] at s[i]; its length, or NONE
private func time_len[s: str, i: i64] return[i64] {
    if[i + 8 > s.len as i64 || s[i + 2] != 58 || s[i + 5] != 58] {
        return NONE;
    };
    expr h   = two[s, i];
    expr m   = two[s, i + 3];
    expr sec = two[s, i + 6];
    if[h < 0 || h > 23 || m < 0 || m > 59 || sec < 0 || sec > 60] {
        return NONE;
    };
    mut k = i + 8;
    if[k < s.len as i64 && s[k] == 46] {
        set k += 1;
        expr f0 = k;
        limit[k < s.len as i64 && is_digit[s[k]]][k += 1] {};
        if[k == f0] {
            return NONE;
        };
    };
    return k - i;
}

// Z or +HH:MM / -HH:MM at s[i]; its length, or NONE
private func offset_len[s: str, i: i64] return[i64] {
    if[i >= s.len as i64] {
        return NONE;
    };
    if[s[i] == 90 || s[i] == 122] {
        return 1;
    };
    if[(s[i] == 43 || s[i] == 45) && i + 6 <= s.len as i64 && s[i + 3] == 58] {
        expr h = two[s, i + 1];
        expr m = two[s, i + 4];
        if[h >= 0 && h <= 23 && m >= 0 && m <= 59] {
            return 6;
        };
    };
    return NONE;
}

// a date, time or date-time token: the whole token must be one
private func datetime_ok[s: str] return[bool] {
    expr n = s.len as i64;
    if[n >= 3 && s[2] == 58] {
        return time_len[s, 0] == n;
    };
    if[!date_ok[s, 0]] {
        return false;
    };
    if[n == 10] {
        return true;
    };
    if[s[10] != 84 && s[10] != 116 && s[10] != 32] {
        return false;
    };
    expr tl = time_len[s, 11];
    if[tl < 0] {
        return false;
    };
    if[11 + tl == n] {
        return true;
    };
    return offset_len[s, 11 + tl] == n - 11 - tl;
}

private func number_or_date[
    d: inout document::document,
    src: str,
    c: document::cursor,
] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = c.pos;
    // the token: number/date characters; a space joins a date to a time
    limit[c.pos < n] {
        expr ch = src[c.pos];
        if[is_bare[ch] || ch == 43 || ch == 46 || ch == 58] {
            set c.pos += 1;
        } else if[ch == 32 && c.pos - start == 10 && c.pos + 3 < n && is_digit[src[c.pos + 1]] && is_digit[src[c.pos + 2]] && src[c.pos + 3] == 58 && date_ok[src, start]] {
            set c.pos += 1;
        } else {
            break;
        };
    };
    expr tok = src[start until c.pos];
    expr tn  = tok.len as i64;
    if[tn == 0] {
        return d.fail[document::E_CHAR, start];
    };
    if[strings::equal[tok, "true"]] {
        return d.add_bool[true];
    };
    if[strings::equal[tok, "false"]] {
        return d.add_bool[false];
    };
    // dates and times
    if[(tn >= 10 && tok[4] == 45 && is_digit[tok[0]]) || (tn >= 8 && tok[2] == 58)] {
        if[!datetime_ok[tok]] {
            return d.fail[document::E_DATETIME, start];
        };
        expr at = d.push_str[tok]?;
        return d.add[document::DATETIME, at, tn];
    };
    mut body     = tok;
    mut sign: u8 = 0;
    if[tok[0] == 43 || tok[0] == 45] {
        set sign = tok[0];
        set body = tok[1 until tok.len];
    };
    expr bn = body.len as i64;
    if[strings::equal[body, "inf"]] {
        if[sign == 45] {
            return d.add_float[0.0 - 1.0 / 0.0];
        };
        return d.add_float[1.0 / 0.0];
    };
    if[strings::equal[body, "nan"]] {
        return d.add_float[0.0 / 0.0];
    };
    if[bn == 0] {
        return d.fail[document::E_NUMBER, start];
    };
    // 0x / 0o / 0b: unsigned, no sign allowed
    if[bn > 2 && body[0] == 48 && (body[1] == 120 || body[1] == 111 || body[1] == 98)] {
        mut radix: i64 = 16;
        if[body[1] == 111] {
            set radix = 8;
        };
        if[body[1] == 98] {
            set radix = 2;
        };
        expr ds = body[2 until body.len];
        if[sign != 0 || !digits_ok[ds, radix]] {
            return d.fail[document::E_NUMBER, start];
        };
        expr v = radix_int[ds, radix];
        if[v < 0] {
            return d.fail[document::E_NUMBER, start];
        };
        return d.add_int[v];
    };
    // decimal integer or float; validate the shape
    mut i: i64       = 0;
    mut int_end: i64 = 0;
    limit[i < bn && (is_digit[body[i]] || body[i] == 95)][i += 1] {};
    set int_end = i;
    expr ipart  = body[0 until int_end];
    if[!digits_ok[ipart, 10]] {
        return d.fail[document::E_NUMBER, start];
    };
    if[ipart.len > 1 && ipart[0] == 48] {
        return d.fail[document::E_NUMBER, start];
    };
    mut is_float = false;
    if[i < bn && body[i] == 46] {
        set is_float = true;
        set i += 1;
        expr f0 = i;
        limit[i < bn && (is_digit[body[i]] || body[i] == 95)][i += 1] {};
        if[!digits_ok[body[f0 until i], 10]] {
            return d.fail[document::E_NUMBER, start];
        };
    };
    if[i < bn && (body[i] == 101 || body[i] == 69)] {
        set is_float = true;
        set i += 1;
        if[i < bn && (body[i] == 43 || body[i] == 45)] {
            set i += 1;
        };
        expr e0 = i;
        limit[i < bn && (is_digit[body[i]] || body[i] == 95)][i += 1] {};
        if[!digits_ok[body[e0 until i], 10]] {
            return d.fail[document::E_NUMBER, start];
        };
    };
    if[i != bn] {
        return d.fail[document::E_NUMBER, start];
    };
    if[is_float] {
        match document::parse_float[tok, true] {
            Ok[f] => { return d.add_float[f]; },
            Err[e] => { return d.fail[document::E_NUMBER, start]; },
        };
    };
    // strip underscores, then parse with overflow checking
    mut buf: array[u8, 32];
    mut k: i64 = 0;
    over[j = 0 until tn] {
        if[tok[j] != 95] {
            if[k >= 32] {
                return d.fail[document::E_NUMBER, start];
            };
            set buf[k] = tok[j];
            set k += 1;
        };
    };
    match strings::parse_i64[buf[0 until k] as str] {
        Ok[v] => { return d.add_int[v]; },
        Err[e] => { return d.fail[document::E_NUMBER, start]; },
    };
}

private func value[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.pos >= n] {
        return d.fail[document::E_END, c.pos];
    };
    expr ch = src[c.pos];
    if[ch == 34 || ch == 39] {
        expr at = string_any[d, src, c, true]?;
        return d.add_text[document::STRING, at];
    };
    if[ch == 91] {
        return parse_array[d, src, c, st];
    };
    if[ch == 123] {
        return inline_table[d, src, c, st];
    };
    return number_or_date[d, src, c];
}

private func parse_array[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    set c.pos += 1;
    expr arr = d.add_array[]?;
    d.set_flags[arr, F_FROZEN];
    limit {
        skip_ws_nl[d, src, c]?;
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        if[src[c.pos] == 93] {
            set c.pos += 1;
            set c.depth -= 1;
            return Ok[arr];
        };
        expr v = value[d, src, c, st]?;
        d.append[arr, v];
        skip_ws_nl[d, src, c]?;
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        if[src[c.pos] == 44] {
            set c.pos += 1;
        } else if[src[c.pos] != 93] {
            return d.fail[document::E_CHAR, c.pos];
        };
    };
    return Ok[arr];
}

// key = value into table t (dotted keys create F_DOTTED tables)
private func keyval[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    t: i64,
] return[i64!document::FormatError] {
    expr at   = c.pos;
    expr nseg = key[d, src, c, st]?;
    if[c.pos >= src.len as i64 || src[c.pos] != 61] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos += 1;
    skip_blank[src, c];
    // walk / create the intermediate tables
    mut cur = t;
    over[i = 0 until nseg - 1] {
        expr ch = child[d, st, cur, i];
        if[ch == NONE] {
            set cur = new_table[d, st, cur, i, F_DOTTED]?;
        } else {
            if[d.kind[ch] != document::TABLE || (d.flags[ch] & F_DOTTED) == 0 || (d.flags[ch] & F_FROZEN) != 0] {
                return d.fail[document::E_REDEFINED, at];
            };
            set cur = ch;
        };
    };
    if[child[d, st, cur, nseg - 1] != NONE] {
        return d.fail[document::E_DUPLICATE, at];
    };
    // remember the final segment before the value parse reuses st.segs
    expr koff = st.segs.get[(nseg - 1) * 2];
    expr klen = st.segs.get[(nseg - 1) * 2 + 1];
    expr v    = value[d, src, c, st]?;
    d.append_keyed[cur, koff, klen, v];
    return Ok[v];
}

private func freeze[d: document::document, t: i64] {
    d.set_flags[t, d.flags[t] | F_FROZEN];
    mut ch = d.first[t];
    limit[ch != NONE] {
        if[d.kind[ch] == document::TABLE] {
            freeze[d, ch];
        };
        set ch = d.next[ch];
    };
}

private func inline_table[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    set c.pos += 1;
    expr t = d.add_table[]?;
    skip_blank[src, c];
    if[c.pos < n && src[c.pos] == 125] {
        set c.pos += 1;
        set c.depth -= 1;
        freeze[d, t];
        return Ok[t];
    };
    limit {
        skip_blank[src, c];
        keyval[d, src, c, st, t]?;
        skip_blank[src, c];
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        if[src[c.pos] == 125] {
            set c.pos += 1;
            set c.depth -= 1;
            freeze[d, t];
            return Ok[t];
        };
        if[src[c.pos] != 44] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
    };
    return Ok[t];
}

// ---- headers ---------------------------------------------------------------------------------

// [a.b.c] or [[a.b.c]]: the table that key/value pairs now go into
private func header[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    root: i64,
] return[i64!document::FormatError] {
    expr n   = src.len as i64;
    expr at  = c.pos;
    expr aot = c.pos + 1 < n && src[c.pos + 1] == 91;
    if[aot] {
        set c.pos += 2;
    } else {
        set c.pos += 1;
    };
    expr nseg = key[d, src, c, st]?;
    if[aot] {
        if[c.pos + 1 >= n || src[c.pos] != 93 || src[c.pos + 1] != 93] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 2;
    } else {
        if[c.pos >= n || src[c.pos] != 93] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
    };
    mut cur = root;
    over[i = 0 until nseg - 1] {
        expr ch = child[d, st, cur, i];
        if[ch == NONE] {
            set cur = new_table[d, st, cur, i, 0]?;
        } else if[d.kind[ch] == document::TABLE && (d.flags[ch] & F_FROZEN) == 0] {
            set cur = ch;
        } else if[d.kind[ch] == document::ARRAY && (d.flags[ch] & F_AOT) != 0] {
            set cur = d.at[ch, d.len[ch] - 1];
        } else {
            return d.fail[document::E_REDEFINED, at];
        };
    };
    expr last = nseg - 1;
    expr ch   = child[d, st, cur, last];
    if[aot] {
        mut arr = ch;
        if[arr == NONE] {
            set arr = d.add_array[]?;
            d.set_flags[arr, F_AOT];
            d.append_keyed[cur, st.segs.get[last * 2], st.segs.get[last * 2 + 1], arr];
        } else if[d.kind[arr] != document::ARRAY || (d.flags[arr] & F_AOT) == 0] {
            return d.fail[document::E_REDEFINED, at];
        };
        expr t = d.add_table[]?;
        d.set_flags[t, F_EXPLICIT];
        d.append[arr, t];
        return Ok[t];
    };
    if[ch == NONE] {
        return new_table[d, st, cur, last, F_EXPLICIT];
    };
    if[d.kind[ch] != document::TABLE || (d.flags[ch] & (F_EXPLICIT | F_DOTTED | F_FROZEN)) != 0] {
        return d.fail[document::E_REDEFINED, at];
    };
    d.set_flags[ch, d.flags[ch] | F_EXPLICIT];
    return Ok[ch];
}

// Parse a TOML document into d; the root table.
func parse[d: inout document::document, src: str, a: allocator::allocator] return[i64!document::FormatError] {
    mut c  = document::cursor_new[];
    mut st = state[table = 0, segs = vector_new[i64][a]];
    expr r = parse_into[d, src, c, st];
    st.segs.deinit[];
    return r;
}

private func parse_into[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF] {
        set c.pos = 3;
    };
    expr root = d.add_table[]?;
    d.set_flags[root, F_EXPLICIT];
    set st.table = root;
    limit {
        skip_blank[src, c];
        skip_comment[d, src, c]?;
        if[c.pos >= n] {
            return Ok[root];
        };
        if[!newline[src, c]] {
            expr ch = src[c.pos];
            if[ch == 91] {
                set st.table = header[d, src, c, st, root]?;
            } else {
                keyval[d, src, c, st, st.table]?;
            };
            // the rest of the line: blanks, a comment, then a newline or the end
            skip_blank[src, c];
            skip_comment[d, src, c]?;
            if[c.pos < n && !newline[src, c]] {
                return d.fail[document::E_CHAR, c.pos];
            };
        };
    };
    return Ok[root];
}

/*
 * ---- writing ---------------------------------------------------------------------------------
 *
 * toml::write[d, root, w] writes a TABLE as a TOML document: each table's
 * plain keys first, then sub-tables as [a.b] headers and arrays whose
 * elements are all tables as [[a.b]] blocks; other arrays and tables
 * nested inside arrays are written inline. Tables holding only tables get
 * no header of their own (TOML creates them implicitly); empty tables do.
 * NULL has no TOML form: Err[Unsupported]. Parsing the output gives back
 * the same tree (checked over toml-test's valid cases).
 */

// the key path of the table being written (child node ids)
store keypath {
    mut ids:   array[i64, 128];
    mut n:     i64;
    mut wrote: bool;
}

private func bare_ok[s: str] return[bool] {
    if[s.len == 0] {
        return false;
    };
    over[i = 0 until s.len] {
        if[!is_bare[s[i]]] {
            return false;
        };
    };
    return true;
}

private func hex_digit[v: i64] return[u8] {
    return "0123456789ABCDEF"[v & 15];
}

// a TOML basic string
func write_string[w: writer::writer, s: str] return[i64!errors::CoreError] {
    w.write_byte[34]?;
    mut run: i64 = 0;
    over[i = 0 until s.len] {
        expr ch = s[i];
        if[ch < 32 || ch == 34 || ch == 92 || ch == 127] {
            if[i as i64 > run] {
                w.write_str[s[run until i]]?;
            };
            set run = i as i64 + 1;
            if[ch == 34] { w.write_str["\\\""]?; }
            else if[ch == 92] { w.write_str["\\\\"]?; }
            else if[ch == 10] { w.write_str["\\n"]?; }
            else if[ch == 9] { w.write_str["\\t"]?; }
            else if[ch == 13] { w.write_str["\\r"]?; }
            else if[ch == 8] { w.write_str["\\b"]?; }
            else if[ch == 12] { w.write_str["\\f"]?; }
            else {
                w.write_str["\\u00"]?;
                w.write_byte[hex_digit[(ch >> 4) as i64]]?;
                w.write_byte[hex_digit[(ch & 15) as i64]]?;
            };
        };
    };
    if[s.len as i64 > run] {
        w.write_str[s[run until s.len]]?;
    };
    return w.write_byte[34];
}

private func write_key[w: writer::writer, s: str] return[i64!errors::CoreError] {
    if[bare_ok[s]] {
        return w.write_str[s];
    };
    return write_string[w, s];
}

// an array every element of which is a table (written as [[...]])
private func is_aot[d: document::document, n: i64] return[bool] {
    if[d.kind[n] != document::ARRAY || d.len[n] == 0] {
        return false;
    };
    mut ch = d.first[n];
    limit[ch != NONE] {
        if[d.kind[ch] != document::TABLE] {
            return false;
        };
        set ch = d.next[ch];
    };
    return true;
}

private func is_section[d: document::document, n: i64] return[bool] {
    return d.kind[n] == document::TABLE || is_aot[d, n];
}

// a value in key = value position (or inside an inline array / table)
private func write_value[d: document::document, n: i64, w: writer::writer] return[i64!errors::CoreError] {
    expr k = d.kind[n];
    if[k == document::STRING] {
        return write_string[w, d.text_of[n]];
    };
    if[k == document::INT] {
        return json::write_int[w, d.as_int[n]];
    };
    if[k == document::FLOAT] {
        // format_f64 gives "inf", "-inf" and "nan" as TOML spells them
        return json::write_float[w, d.as_float[n]];
    };
    if[k == document::BOOL] {
        if[d.as_bool[n]] {
            return w.write_str["true"];
        };
        return w.write_str["false"];
    };
    if[k == document::DATETIME] {
        return w.write_str[d.text_of[n]];
    };
    if[k == document::ARRAY || k == document::TABLE] {
        expr is_table = k == document::TABLE;
        if[is_table] {
            w.write_byte[123]?;
        } else {
            w.write_byte[91]?;
        };
        mut ch   = d.first[n];
        mut more = false;
        limit[ch != NONE] {
            if[more] {
                w.write_str[", "]?;
            };
            if[is_table] {
                write_key[w, d.key_of[ch]]?;
                w.write_str[" = "]?;
            };
            write_value[d, ch, w]?;
            set more = true;
            set ch   = d.next[ch];
        };
        if[is_table] {
            return w.write_byte[125];
        };
        return w.write_byte[93];
    };
    return Err[errors::CoreError.Unsupported];
}

private func write_header[
    d: document::document,
    w: writer::writer,
    kp: keypath,
    aot: bool,
] return[i64!errors::CoreError] {
    if[kp.wrote] {
        w.write_byte[10]?;
    };
    set kp.wrote = true;
    if[aot] {
        w.write_str["[["]?;
    } else {
        w.write_byte[91]?;
    };
    over[i = 0 until kp.n] {
        if[i > 0] {
            w.write_byte[46]?;
        };
        write_key[w, d.key_of[kp.ids[i]]]?;
    };
    if[aot] {
        return w.write_str["]]\n"];
    };
    return w.write_str["]\n"];
}

private func write_body[d: document::document, t: i64, w: writer::writer, kp: keypath] return[i64!errors::CoreError] {
    mut ch = d.first[t];
    limit[ch != NONE] {
        if[!is_section[d, ch]] {
            write_key[w, d.key_of[ch]]?;
            w.write_str[" = "]?;
            write_value[d, ch, w]?;
            w.write_byte[10]?;
            set kp.wrote = true;
        };
        set ch = d.next[ch];
    };
    set ch = d.first[t];
    limit[ch != NONE] {
        if[is_section[d, ch]] {
            if[kp.n >= 128] {
                return Err[errors::CoreError.Overflow];
            };
            set kp.ids[kp.n] = ch;
            set kp.n += 1;
            if[d.kind[ch] == document::TABLE] {
                // a header when the table has values of its own, or nothing at all
                mut plain = d.len[ch] == 0;
                mut g     = d.first[ch];
                limit[g != NONE] {
                    if[!is_section[d, g]] {
                        set plain = true;
                    };
                    set g = d.next[g];
                };
                if[plain] {
                    write_header[d, w, kp, false]?;
                };
                write_body[d, ch, w, kp]?;
            } else {
                mut e = d.first[ch];
                limit[e != NONE] {
                    write_header[d, w, kp, true]?;
                    write_body[d, e, w, kp]?;
                    set e = d.next[e];
                };
            };
            set kp.n -= 1;
        };
        set ch = d.next[ch];
    };
    return Ok[0];
}

// TABLE root as a TOML document
func write[d: document::document, root: i64, w: writer::writer] return[i64!errors::CoreError] {
    if[d.kind[root] != document::TABLE] {
        return Err[errors::CoreError.InvalidArgument];
    };
    mut kp = keypath[n = 0, wrote = false];
    return write_body[d, root, w, kp];
}
