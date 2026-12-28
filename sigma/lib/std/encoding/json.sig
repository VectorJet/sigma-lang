/*
 * std/encoding/json — JSON (RFC 8259) into a document tree.
 *
 *   mut d = document::document_new[a];
 *   match json::parse[d, text] {
 *       Ok[root] => { d.as_int[d.path[root, "server.port"]] ... },
 *       Err[e] => { document::describe[d.err_code] at d.err_offset },
 *   };
 *
 * Strict by default: one value, no comments, no trailing commas, no
 * leading zeros, no raw control characters in strings, the input must be
 * valid UTF-8 and lone surrogate escapes are rejected. Integers that fit
 * in i64 become INT; everything else numeric (fractions, exponents, big
 * integers) becomes FLOAT. Objects are TABLE nodes; duplicate keys are kept
 * in order and `get` answers the last one (RFC 8259 leaves this open).
 * Checked against nst/JSONTestSuite (build/external/formats/JSONTestSuite).
 */

mode[functional];

use[std::core::strings];
use[std::core::errors];
use[std::io::writer];
use[std::encoding::document];

private func json_ws[c: u8] return[bool] {
    return c == 32 || c == 9 || c == 10 || c == 13;
}

private func skip_ws[src: str, c: document::cursor] {
    expr n = src.len as i64;
    limit[c.pos < n && json_ws[src[c.pos]]][c.pos += 1] {};
}

private func is_digit[c: u8] return[bool] {
    return c >= 48 && c <= 57;
}

// a string body after the opening quote; leaves the bytes in the pool and
// returns the pool offset of the first one (the length is mark - start)
private func string_body[d: inout document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = d.mark[];
    limit {
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        expr ch = src[c.pos];
        if[ch == 34] {
            set c.pos += 1;
            return Ok[start];
        };
        if[ch < 32] {
            return d.fail[document::E_CONTROL, c.pos];
        };
        if[ch == 92] {
            if[c.pos + 1 >= n] {
                return d.fail[document::E_UNCLOSED, c.pos];
            };
            expr e = src[c.pos + 1];
            set c.pos += 2;
            if[e == 34 || e == 92 || e == 47] {
                d.push_byte[e]?;
            } else if[e == 98] {
                d.push_byte[8]?;
            } else if[e == 102] {
                d.push_byte[12]?;
            } else if[e == 110] {
                d.push_byte[10]?;
            } else if[e == 114] {
                d.push_byte[13]?;
            } else if[e == 116] {
                d.push_byte[9]?;
            } else if[e == 117] {
                mut cp = document::hex_run[src, c.pos, 4];
                if[cp < 0] {
                    return d.fail[document::E_ESCAPE, c.pos - 2];
                };
                set c.pos += 4;
                if[cp >= 0xD800 && cp <= 0xDBFF] {
                    // a high surrogate must be followed by \u low surrogate
                    if[c.pos + 6 > n || src[c.pos] != 92 || src[c.pos + 1] != 117] {
                        return d.fail[document::E_ESCAPE, c.pos - 6];
                    };
                    expr lo = document::hex_run[src, c.pos + 2, 4];
                    if[lo < 0xDC00 || lo > 0xDFFF] {
                        return d.fail[document::E_ESCAPE, c.pos];
                    };
                    set cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                    set c.pos += 6;
                } else if[cp >= 0xDC00 && cp <= 0xDFFF] {
                    return d.fail[document::E_ESCAPE, c.pos - 6];
                };
                d.push_utf8[cp]?;
            } else {
                return d.fail[document::E_ESCAPE, c.pos - 2];
            };
        } else if[ch < 128] {
            d.push_byte[ch]?;
            set c.pos += 1;
        } else {
            expr k = document::utf8_len_at[src, c.pos];
            if[k == 0] {
                return d.fail[document::E_UTF8, c.pos];
            };
            over[j = 0 until k] {
                d.push_byte[src[c.pos + j]]?;
            };
            set c.pos += k;
        };
    };
    return d.fail[document::E_END, c.pos];
}

private func number[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n       = src.len as i64;
    expr start   = c.pos;
    mut integral = true;
    if[c.pos < n && src[c.pos] == 45] {
        set c.pos += 1;
    };
    if[c.pos >= n || !is_digit[src[c.pos]]] {
        return d.fail[document::E_NUMBER, start];
    };
    if[src[c.pos] == 48] {
        set c.pos += 1;
        if[c.pos < n && is_digit[src[c.pos]]] {
            return d.fail[document::E_NUMBER, start];
        };
    } else {
        limit[c.pos < n && is_digit[src[c.pos]]][c.pos += 1] {};
    };
    if[c.pos < n && src[c.pos] == 46] {
        set integral = false;
        set c.pos += 1;
        if[c.pos >= n || !is_digit[src[c.pos]]] {
            return d.fail[document::E_NUMBER, start];
        };
        limit[c.pos < n && is_digit[src[c.pos]]][c.pos += 1] {};
    };
    if[c.pos < n && (src[c.pos] == 101 || src[c.pos] == 69)] {
        set integral = false;
        set c.pos += 1;
        if[c.pos < n && (src[c.pos] == 43 || src[c.pos] == 45)] {
            set c.pos += 1;
        };
        if[c.pos >= n || !is_digit[src[c.pos]]] {
            return d.fail[document::E_NUMBER, start];
        };
        limit[c.pos < n && is_digit[src[c.pos]]][c.pos += 1] {};
    };
    expr text = src[start until c.pos];
    if[integral] {
        match strings::parse_i64[text] {
            Ok[v] => { return d.add_int[v]; },
            Err[e] => {},
        };
    };
    match document::parse_float[text, false] {
        Ok[f] => { return d.add_float[f]; },
        Err[e] => { return d.fail[document::E_NUMBER, start]; },
    };
}

private func literal[src: str, c: document::cursor, lit: str] return[bool] {
    expr n = lit.len as i64;
    if[c.pos + n > src.len as i64] {
        return false;
    };
    if[!strings::equal[src[c.pos until c.pos + n], lit]] {
        return false;
    };
    set c.pos += n;
    return true;
}

private func value[d: inout document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n = src.len as i64;
    skip_ws[src, c];
    if[c.pos >= n] {
        return d.fail[document::E_END, c.pos];
    };
    expr ch = src[c.pos];
    if[ch == 123] {
        return parse_object[d, src, c];
    };
    if[ch == 91] {
        return parse_array[d, src, c];
    };
    if[ch == 34] {
        set c.pos += 1;
        expr at = string_body[d, src, c]?;
        return d.add_text[document::STRING, at];
    };
    if[ch == 45 || is_digit[ch]] {
        return number[d, src, c];
    };
    if[literal[src, c, "true"]] {
        return d.add_bool[true];
    };
    if[literal[src, c, "false"]] {
        return d.add_bool[false];
    };
    if[literal[src, c, "null"]] {
        return d.add_null[];
    };
    return d.fail[document::E_CHAR, c.pos];
}

private func parse_array[d: inout document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    set c.pos += 1;
    expr arr = d.add_array[]?;
    skip_ws[src, c];
    if[c.pos < n && src[c.pos] == 93] {
        set c.pos += 1;
        set c.depth -= 1;
        return Ok[arr];
    };
    limit {
        expr v = value[d, src, c]?;
        d.append[arr, v];
        skip_ws[src, c];
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        if[src[c.pos] == 93] {
            set c.pos += 1;
            set c.depth -= 1;
            return Ok[arr];
        };
        if[src[c.pos] != 44] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
    };
    return Ok[arr];
}

private func parse_object[
    d: inout document::document,
    src: str,
    c: document::cursor,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    set c.pos += 1;
    expr obj = d.add_table[]?;
    skip_ws[src, c];
    if[c.pos < n && src[c.pos] == 125] {
        set c.pos += 1;
        set c.depth -= 1;
        return Ok[obj];
    };
    limit {
        skip_ws[src, c];
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        if[src[c.pos] != 34] {
            return d.fail[document::E_KEY, c.pos];
        };
        set c.pos += 1;
        expr koff = string_body[d, src, c]?;
        expr klen = d.mark[] - koff;
        skip_ws[src, c];
        if[c.pos >= n || src[c.pos] != 58] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
        expr v = value[d, src, c]?;
        d.append_keyed[obj, koff, klen, v];
        skip_ws[src, c];
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        if[src[c.pos] == 125] {
            set c.pos += 1;
            set c.depth -= 1;
            return Ok[obj];
        };
        if[src[c.pos] != 44] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
    };
    return Ok[obj];
}

// Parse one JSON text into d; the root node. Nodes are appended, so one
// document can hold several parses (call d.clear[] to start over).
func parse[d: inout document::document, src: str] return[i64!document::FormatError] {
    mut c = document::cursor_new[];
    // a UTF-8 byte order mark is tolerated (RFC 8259 section 8.1)
    if[src.len >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF] {
        set c.pos = 3;
    };
    expr root = value[d, src, c]?;
    skip_ws[src, c];
    if[c.pos != src.len as i64] {
        return d.fail[document::E_TRAILING, c.pos];
    };
    return Ok[root];
}

// ---- writing ---------------------------------------------------------------------------------

// s as a JSON string literal (quotes included; control characters, '"'
// and '\' escaped; other bytes copied, so UTF-8 passes through)
func write_string[w: writer::writer, s: str] return[i64!errors::CoreError] {
    w.write_byte[34]?;
    mut run: i64 = 0;
    over[i = 0 until s.len] {
        expr ch = s[i];
        if[ch < 32 || ch == 34 || ch == 92] {
            if[i as i64 > run] {
                w.write_str[s[run until i]]?;
            };
            set run = i as i64 + 1;
            w.write_byte[92]?;
            if[ch == 34 || ch == 92] {
                w.write_byte[ch]?;
            } else if[ch == 10] {
                w.write_byte[110]?;
            } else if[ch == 9] {
                w.write_byte[116]?;
            } else if[ch == 13] {
                w.write_byte[114]?;
            } else if[ch == 8] {
                w.write_byte[98]?;
            } else if[ch == 12] {
                w.write_byte[102]?;
            } else {
                w.write_str["u00"]?;
                w.write_byte["0123456789abcdef"[(ch >> 4) as i64]]?;
                w.write_byte["0123456789abcdef"[(ch & 15) as i64]]?;
            };
        };
    };
    if[s.len as i64 > run] {
        w.write_str[s[run until s.len]]?;
    };
    return w.write_byte[34];
}

func write_int[w: writer::writer, v: i64] return[i64!errors::CoreError] {
    mut buf: array[u8, 24];
    expr k = strings::write_i64[buf[..], v];
    w.write_str[buf[0 until k] as str]?;
    return Ok[k];
}

func write_float[w: writer::writer, v: f64] return[i64!errors::CoreError] {
    mut buf: array[u8, 40];
    expr k = document::format_float[buf[..], v];
    w.write_str[buf[0 until k] as str]?;
    return Ok[k];
}

private func indent[w: writer::writer, depth: i64, indent_by: i64] return[i64!errors::CoreError] {
    w.write_byte[10]?;
    return w.repeat[32, depth * indent_by];
}

private func write_node[
    d: document::document,
    n: i64,
    w: writer::writer,
    indent_by: i64,
    depth: i64,
] return[i64!errors::CoreError] {
    expr k = d.kind[n];
    if[k == document::NULL] {
        return w.write_str["null"];
    };
    if[k == document::BOOL] {
        if[d.as_bool[n]] {
            return w.write_str["true"];
        };
        return w.write_str["false"];
    };
    if[k == document::INT] {
        return write_int[w, d.as_int[n]];
    };
    if[k == document::FLOAT] {
        // JSON has no inf/nan: they become null
        expr f = d.as_float[n];
        if[f != f || f - f != 0.0] {
            return w.write_str["null"];
        };
        return write_float[w, f];
    };
    if[k == document::STRING || k == document::DATETIME] {
        return write_string[w, d.text_of[n]];
    };
    expr is_table = k == document::TABLE;
    if[is_table] {
        w.write_byte[123]?;
    } else {
        w.write_byte[91]?;
    };
    mut ch   = d.first[n];
    mut more = false;
    limit[ch != document::NONE] {
        if[more] {
            w.write_byte[44]?;
        };
        if[indent_by > 0] {
            indent[w, depth + 1, indent_by]?;
        };
        if[is_table] {
            write_string[w, d.key_of[ch]]?;
            w.write_byte[58]?;
            if[indent_by > 0] {
                w.write_byte[32]?;
            };
        };
        write_node[d, ch, w, indent_by, depth + 1]?;
        set more = true;
        set ch   = d.next[ch];
    };
    if[more && indent_by > 0] {
        indent[w, depth, indent_by]?;
    };
    if[is_table] {
        return w.write_byte[125];
    };
    return w.write_byte[93];
}

// node n of d as compact JSON
func write[d: document::document, n: i64, w: writer::writer] return[i64!errors::CoreError] {
    return write_node[d, n, w, 0, 0];
}

// node n of d as JSON indented by `indent_by` spaces per level
func write_pretty[d: document::document, n: i64, w: writer::writer, indent_by: i64] return[i64!errors::CoreError] {
    return write_node[d, n, w, indent_by, 0];
}
