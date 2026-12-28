/*
 * std/encoding/yaml — YAML 1.2 into a document tree.
 *
 *   mut d = document::document_new[a];
 *   match yaml::parse[d, text, a] {
 *       Ok[root] => { d.text_of[d.path[root, "spec.image"]] ... },
 *       Err[e] => { document::describe[d.err_code] at d.err_offset },
 *   };
 *   yaml::parse_stream[d, text, a]      every document, as an ARRAY
 *
 * Supported: block mappings (implicit and `? ` explicit keys) and
 * sequences (including compact `- a: 1` forms), flow collections, plain,
 * single- and double-quoted scalars with line folding, literal and folded
 * block scalars with indentation and chomping indicators, anchors and
 * aliases (an alias is a copy of the anchored node), tags, directives and
 * multi-document streams. Untagged plain scalars are resolved with the
 * YAML 1.2 core schema (null, bool, int incl. 0o/0x, float incl. .inf/.nan,
 * else string); quoted scalars are strings; !!str/!!int/!!float/!!bool/
 * !!null force a type, other tags are kept as untyped.
 *
 * The tree is JSON-shaped: mapping keys are strings. A scalar key keeps
 * its text (`1: x` has key "1"); a collection used as a key (legal YAML,
 * no JSON equivalent) gets the key "". Duplicate scalar keys are errors.
 * Checked with the yaml-test-suite (build/external/formats/yaml-test-suite-data).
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

const NONE: i64 = 0 - 1;

// node flag: the value's key was not a scalar (null or a collection), so
// its "" key is a stand-in, exempt from duplicate checks and written back
// as an empty key
const F_COMPLEX_KEY: i64 = 1 << 40;

// where a block node appears
const CTX_BLOCK: i64   = 0; // on its own line(s)
const CTX_INLINE: i64  = 1; // after "key: " on the same line: no block collections
const CTX_COMPACT: i64 = 2; // after "- " or "? " on the same line: compact collections allowed

// parser state
store state {
    // anchors: (name offset, name length, node) triples; names live in the pool
    mut anchors: vector::vector[i64];
    // %TAG handles declared for the current document: (offset, length) pairs
    mut handles: vector::vector[i64];
    // properties of the node being parsed
    mut anchor_off: i64;
    mut anchor_len: i64;
    mut tag_off:    i64;
    mut tag_len:    i64;
    // a %YAML directive was seen for the coming document
    mut yaml_seen: bool;
    // the last key parsed: pool text, and whether it was a scalar
    mut koff:    i64;
    mut klen:    i64;
    mut kscalar: bool;
    // a scalar just parsed: pool text, and whether it was plain
    mut plain: bool;
}

// record a failure from a function that returns bool
private func bfail[d: document::document, code: i64, off: i64] return[bool!document::FormatError] {
    d.fail[code, off]?;
    return Ok[false];
}

// ---- characters and lines --------------------------------------------------------------------

private func yaml_ws[c: u8] return[bool] {
    return c == 32 || c == 9;
}

private func is_break[c: u8] return[bool] {
    return c == 10 || c == 13;
}

private func is_flow_ind[c: u8] return[bool] {
    return c == 44 || c == 91 || c == 93 || c == 123 || c == 125;
}

// blank (space, tab, line break) or the end at src[i]
private func blank_at[src: str, i: i64] return[bool] {
    if[i >= src.len as i64] {
        return true;
    };
    expr c = src[i];
    return yaml_ws[c] || is_break[c];
}

private func line_start[src: str, pos: i64] return[i64] {
    mut i = pos;
    limit[i > 0 && src[i - 1] != 10][i -= 1] {};
    return i;
}

private func column[src: str, pos: i64] return[i64] {
    return pos - line_start[src, pos];
}

// "---" or "..." at the start of a line, followed by a blank
private func doc_marker[src: str, pos: i64] return[bool] {
    expr n = src.len as i64;
    if[pos + 3 > n || column[src, pos] != 0] {
        return false;
    };
    expr c = src[pos];
    if[(c != 45 && c != 46) || src[pos + 1] != c || src[pos + 2] != c] {
        return false;
    };
    return blank_at[src, pos + 3];
}

private func skip_ws[src: str, c: document::cursor] {
    expr n = src.len as i64;
    limit[c.pos < n && yaml_ws[src[c.pos]]][c.pos += 1] {};
}

// past one line break (LF, CRLF or CR); false when not at one
private func eat_break[src: str, c: document::cursor] return[bool] {
    expr n = src.len as i64;
    if[c.pos >= n] {
        return false;
    };
    if[src[c.pos] == 13] {
        set c.pos += 1;
        if[c.pos < n && src[c.pos] == 10] {
            set c.pos += 1;
        };
        return true;
    };
    if[src[c.pos] == 10] {
        set c.pos += 1;
        return true;
    };
    return false;
}

private func skip_comment_to_eol[src: str, c: document::cursor] {
    expr n = src.len as i64;
    if[c.pos < n && src[c.pos] == 35] {
        limit[c.pos < n && !is_break[src[c.pos]]][c.pos += 1] {};
    };
}

// Spaces, tabs, comments and line breaks up to the next content. Fails
// on a tab used as indentation before block content. True if content
// follows (false at the end of the input).
private func skip_to_content[
    d: document::document,
    src: str,
    c: document::cursor,
    flow: bool,
] return[bool!document::FormatError] {
    expr n = src.len as i64;
    limit {
        mut tab_indent = false;
        expr ls        = line_start[src, c.pos];
        limit[c.pos < n && yaml_ws[src[c.pos]]][c.pos += 1] {
            if[src[c.pos] == 9 && c.pos >= ls] {
                // only leading whitespace on a fresh line counts as indentation
                set tab_indent = true;
            };
        };
        if[c.pos >= n] {
            return Ok[false];
        };
        if[src[c.pos] == 35] {
            if[c.pos > 0 && !yaml_ws[src[c.pos - 1]] && !is_break[src[c.pos - 1]]] {
                return bfail[d, document::E_CHAR, c.pos];
            };
            skip_comment_to_eol[src, c];
        };
        if[!eat_break[src, c]] {
            if[c.pos >= n] {
                return Ok[false];
            };
            if[tab_indent && !flow && line_ws_only_before[src, c.pos] && (seq_indicator[src, c.pos] || key_indicator[src, c.pos] || implicit_key_ahead[src, c.pos])] {
                return bfail[d, document::E_INDENT, c.pos];
            };
            return Ok[true];
        };
    };
    return Ok[false];
}

// only spaces and tabs between the start of the line and pos, with at least one tab
private func line_ws_only_before[src: str, pos: i64] return[bool] {
    expr ls = line_start[src, pos];
    mut tab = false;
    over[i = ls until pos] {
        if[!yaml_ws[src[i]]] {
            return false;
        };
        if[src[i] == 9] {
            set tab = true;
        };
    };
    return tab;
}

// the spaces (not tabs) that start pos's line
private func leading_spaces[src: str, pos: i64] return[i64] {
    expr ls    = line_start[src, pos];
    mut k: i64 = 0;
    limit[ls + k < pos && src[ls + k] == 32][k += 1] {};
    return k;
}

// content at pos with only spaces before it on its line
private func at_line_content[src: str, pos: i64] return[bool] {
    if[pos >= src.len as i64 || yaml_ws[src[pos]] || is_break[src[pos]] || src[pos] == 35] {
        return false;
    };
    expr ls = line_start[src, pos];
    over[i = ls until pos] {
        if[src[i] != 32] {
            return false;
        };
    };
    return true;
}

// is the line from pos a "key:" line? (a ':' followed by a blank, outside
// quotes and brackets, before any " #" comment)
private func implicit_key_ahead[src: str, pos: i64] return[bool] {
    expr n         = src.len as i64;
    mut i          = pos;
    mut depth: i64 = 0;
    limit[i < n && !is_break[src[i]]] {
        expr ch = src[i];
        if[(ch == 34 || ch == 39) && (i == pos || depth > 0 || src[i - 1] == 32 || src[i - 1] == 9 || src[i - 1] == 91 || src[i - 1] == 123 || src[i - 1] == 44)] {
            // skip a quoted run (single line)
            expr q = ch;
            set i += 1;
            limit[i < n && !is_break[src[i]]] {
                if[q == 39 && src[i] == 39 && i + 1 < n && src[i + 1] == 39] {
                    set i += 2;
                    continue;
                };
                if[q == 34 && src[i] == 92] {
                    set i += 2;
                    continue;
                };
                if[src[i] == q] {
                    break;
                };
                set i += 1;
            };
            if[i >= n || is_break[src[i]]] {
                return false;
            };
            set i += 1;
            continue;
        };
        if[(ch == 38 || ch == 42 || ch == 33) && depth == 0 && (i == pos || yaml_ws[src[i - 1]])] {
            // an anchor, alias or tag token runs to the next blank
            limit[i < n && !blank_at[src, i]][i += 1] {};
            continue;
        };
        if[ch == 91 || ch == 123] {
            if[i == pos || depth > 0] {
                set depth += 1;
            };
        } else if[(ch == 93 || ch == 125) && depth > 0] {
            set depth -= 1;
        } else if[ch == 35 && i > pos && yaml_ws[src[i - 1]]] {
            return false;
        } else if[ch == 58 && depth == 0 && blank_at[src, i + 1]] {
            return true;
        };
        set i += 1;
    };
    return false;
}

// ---- scalars ---------------------------------------------------------------------------------

private func push_n[d: inout document::document, ch: u8, k: i64] return[i64!document::FormatError] {
    over[i = 0 until k] {
        d.push_byte[ch]?;
    };
    return Ok[0];
}

/*
 * Fold a line break inside a quoted or plain scalar at c.pos (on the
 * break): trailing whitespace already dropped by the caller; skips the
 * break, blank lines and the next line's leading whitespace, writing a
 * space for one break or a newline per blank line. Fails on a document
 * marker. Returns false at the end of input.
 */
private func fold_break[
    d: inout document::document,
    src: str,
    c: document::cursor,
    emit: bool,
] return[bool!document::FormatError] {
    expr n = src.len as i64;
    eat_break[src, c];
    mut blanks: i64 = 0;
    limit {
        skip_ws[src, c];
        if[c.pos >= n] {
            return Ok[false];
        };
        if[!is_break[src[c.pos]]] {
            break;
        };
        eat_break[src, c];
        set blanks += 1;
    };
    if[doc_marker[src, c.pos]] {
        return bfail[d, document::E_UNCLOSED, c.pos];
    };
    if[emit] {
        if[blanks == 0] {
            d.push_byte[32]?;
        } else {
            push_n[d, 10, blanks]?;
        };
    };
    return Ok[true];
}

private func double_quoted[
    d: inout document::document,
    src: str,
    c: document::cursor,
    indent: i64,
] return[i64!document::FormatError] {
    expr n       = src.len as i64;
    expr start   = d.mark[];
    expr open_at = c.pos;
    set c.pos += 1;
    limit {
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, open_at];
        };
        expr ch = src[c.pos];
        if[ch == 34] {
            set c.pos += 1;
            return Ok[start];
        };
        if[ch == 92] {
            if[c.pos + 1 >= n] {
                return d.fail[document::E_UNCLOSED, open_at];
            };
            expr e  = src[c.pos + 1];
            expr at = c.pos;
            set c.pos += 2;
            if[e == 48] { d.push_byte[0]?; }
            else if[e == 97] { d.push_byte[7]?; }
            else if[e == 98] { d.push_byte[8]?; }
            else if[e == 116 || e == 9] { d.push_byte[9]?; }
            else if[e == 110] { d.push_byte[10]?; }
            else if[e == 118] { d.push_byte[11]?; }
            else if[e == 102] { d.push_byte[12]?; }
            else if[e == 114] { d.push_byte[13]?; }
            else if[e == 101] { d.push_byte[27]?; }
            else if[e == 32] { d.push_byte[32]?; }
            else if[e == 34] { d.push_byte[34]?; }
            else if[e == 47] { d.push_byte[47]?; }
            else if[e == 92] { d.push_byte[92]?; }
            else if[e == 78] { d.push_utf8[0x85]?; }
            else if[e == 95] { d.push_utf8[0xA0]?; }
            else if[e == 76] { d.push_utf8[0x2028]?; }
            else if[e == 80] { d.push_utf8[0x2029]?; }
            else if[e == 120 || e == 117 || e == 85] {
                mut k: i64 = 2;
                if[e == 117] { set k = 4; };
                if[e == 85] { set k = 8; };
                expr cp = document::hex_run[src, c.pos, k];
                if[cp < 0] {
                    return d.fail[document::E_ESCAPE, at];
                };
                set c.pos += k;
                if[!(d.push_utf8[cp]?)] {
                    return d.fail[document::E_ESCAPE, at];
                };
            } else if[is_break[e]] {
                // escaped line break: joins the lines with nothing
                set c.pos -= 1;
                eat_break[src, c];
                skip_ws[src, c];
                limit[c.pos < n && is_break[src[c.pos]]] {
                    eat_break[src, c];
                    d.push_byte[10]?;
                    skip_ws[src, c];
                };
            } else {
                return d.fail[document::E_ESCAPE, at];
            };
        } else if[yaml_ws[ch] || is_break[ch]] {
            // whitespace run: kept unless it ends the line
            mut j = c.pos;
            limit[j < n && yaml_ws[src[j]]][j += 1] {};
            if[j < n && is_break[src[j]]] {
                set c.pos = j;
                if[!(fold_break[d, src, c, true]?)] {
                    return d.fail[document::E_UNCLOSED, open_at];
                };
                if[leading_spaces[src, c.pos] <= indent && src[c.pos] != 34] {
                    return d.fail[document::E_INDENT, c.pos];
                };
            } else {
                limit[c.pos < j][c.pos += 1] {
                    d.push_byte[src[c.pos]]?;
                };
            };
        } else {
            d.push_byte[ch]?;
            set c.pos += 1;
        };
    };
    return Ok[start];
}

private func single_quoted[
    d: inout document::document,
    src: str,
    c: document::cursor,
    indent: i64,
] return[i64!document::FormatError] {
    expr n       = src.len as i64;
    expr start   = d.mark[];
    expr open_at = c.pos;
    set c.pos += 1;
    limit {
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, open_at];
        };
        expr ch = src[c.pos];
        if[ch == 39] {
            if[c.pos + 1 < n && src[c.pos + 1] == 39] {
                d.push_byte[39]?;
                set c.pos += 2;
                continue;
            };
            set c.pos += 1;
            return Ok[start];
        };
        if[yaml_ws[ch] || is_break[ch]] {
            mut j = c.pos;
            limit[j < n && yaml_ws[src[j]]][j += 1] {};
            if[j < n && is_break[src[j]]] {
                set c.pos = j;
                if[!(fold_break[d, src, c, true]?)] {
                    return d.fail[document::E_UNCLOSED, open_at];
                };
                if[leading_spaces[src, c.pos] <= indent && src[c.pos] != 39] {
                    return d.fail[document::E_INDENT, c.pos];
                };
            } else {
                limit[c.pos < j][c.pos += 1] {
                    d.push_byte[src[c.pos]]?;
                };
            };
        } else {
            d.push_byte[ch]?;
            set c.pos += 1;
        };
    };
    return Ok[start];
}

// does a plain scalar stop at src[i]?
private func plain_stops[src: str, i: i64, flow: bool] return[bool] {
    expr n = src.len as i64;
    if[i >= n] {
        return true;
    };
    expr ch = src[i];
    if[is_break[ch]] {
        return true;
    };
    if[ch == 58] {
        if[blank_at[src, i + 1]] {
            return true;
        };
        if[flow && is_flow_ind[src[i + 1]]] {
            return true;
        };
        return false;
    };
    if[ch == 35 && i > 0 && yaml_ws[src[i - 1]]] {
        return true;
    };
    if[flow && is_flow_ind[ch]] {
        return true;
    };
    return false;
}

// one line of a plain scalar from c.pos, trailing blanks dropped
private func plain_line[
    d: document::document,
    src: str,
    c: document::cursor,
    flow: bool,
] return[i64!document::FormatError] {
    mut end = c.pos;
    limit[!plain_stops[src, c.pos, flow]][c.pos += 1] {
        if[!yaml_ws[src[c.pos]]] {
            set end = c.pos + 1;
        };
    };
    return Ok[end];
}

// can a plain scalar start at src[i]?
private func plain_start[src: str, i: i64, flow: bool] return[bool] {
    expr n = src.len as i64;
    if[i >= n] {
        return false;
    };
    expr ch = src[i];
    if[ch == 45 || ch == 63 || ch == 58] {
        // "-", "?", ":" start a plain scalar only when followed by a safe character
        if[i + 1 >= n || blank_at[src, i + 1]] {
            return false;
        };
        return !(flow && is_flow_ind[src[i + 1]]);
    };
    if[is_flow_ind[ch] || ch == 35 || ch == 38 || ch == 42 || ch == 33 || ch == 124 || ch == 62 || ch == 39 || ch == 34 || ch == 37 || ch == 64 || ch == 96] {
        return false;
    };
    return !yaml_ws[ch] && !is_break[ch];
}

// A plain scalar; continuation lines must be indented past `indent`.
// The pool offset of its folded text.
private func plain[
    d: inout document::document,
    src: str,
    c: document::cursor,
    indent: i64,
    flow: bool,
] return[i64!document::FormatError] {
    expr n        = src.len as i64;
    expr start    = d.mark[];
    mut line_from = c.pos;
    mut end       = plain_line[d, src, c, flow]?;
    over[i = line_from until end] {
        d.push_byte[src[i]]?;
    };
    limit {
        // after the content: blanks then a break (else the scalar ended mid-line)
        mut p = c.pos;
        limit[p < n && yaml_ws[src[p]]][p += 1] {};
        if[p >= n || !is_break[src[p]]] {
            return Ok[start];
        };
        // find the next content line, counting blank lines
        mut q           = p;
        mut blanks: i64 = 0 - 1;
        mut seen_break  = false;
        limit[q < n] {
            if[!is_break[src[q]]] {
                break;
            };
            if[src[q] == 13 && q + 1 < n && src[q + 1] == 10] {
                set q += 1;
            };
            set q += 1;
            set blanks += 1;
            set seen_break = true;
            mut r          = q;
            limit[r < n && yaml_ws[src[r]]][r += 1] {};
            set q = r;
        };
        if[q >= n || !seen_break] {
            return Ok[start];
        };
        // the continuation must be indented, not a comment, not a document marker
        expr ls      = line_start[src, q];
        mut ind: i64 = 0;
        limit[ls + ind < n && src[ls + ind] == 32][ind += 1] {};
        if[(!flow && ind <= indent) || src[q] == 35 || doc_marker[src, ls]] {
            return Ok[start];
        };
        if[flow && (src[q] == 93 || src[q] == 125 || src[q] == 44)] {
            set c.pos = q;
            return Ok[start];
        };
        if[!flow && src[q] == 58 && blank_at[src, q + 1]] {
            return Ok[start];
        };
        if[flow && src[q] == 58] {
            set c.pos = q;
            return Ok[start];
        };
        if[blanks == 0] {
            d.push_byte[32]?;
        } else {
            push_n[d, 10, blanks]?;
        };
        set c.pos     = q;
        set line_from = q;
        set end       = plain_line[d, src, c, flow]?;
        over[i = line_from until end] {
            d.push_byte[src[i]]?;
        };
    };
    return Ok[start];
}

// a literal (|) or folded (>) block scalar; c.pos on the indicator
private func block_scalar[
    d: inout document::document,
    src: str,
    c: document::cursor,
    indent: i64,
] return[i64!document::FormatError] {
    expr n      = src.len as i64;
    expr folded = src[c.pos] == 62;
    expr at     = c.pos;
    set c.pos += 1;
    mut chomp: i64    = 0; // -1 strip, 0 clip, 1 keep
    mut explicit: i64 = 0;
    over[k = 0 until 2] {
        if[c.pos < n] {
            expr ch = src[c.pos];
            if[ch == 45 && chomp == 0] {
                set chomp = 0 - 1;
                set c.pos += 1;
            } else if[ch == 43 && chomp == 0] {
                set chomp = 1;
                set c.pos += 1;
            } else if[ch >= 49 && ch <= 57 && explicit == 0] {
                set explicit = (ch - 48) as i64;
                set c.pos += 1;
            };
        };
    };
    if[c.pos < n && !blank_at[src, c.pos]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    skip_ws[src, c];
    if[c.pos < n && src[c.pos] == 35] {
        if[!yaml_ws[src[c.pos - 1]]] {
            return d.fail[document::E_CHAR, c.pos];
        };
        skip_comment_to_eol[src, c];
    };
    if[c.pos < n && !eat_break[src, c]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    mut floor = indent;
    if[floor < 0] {
        set floor = 0;
    };
    // content indentation: explicit, or the first non-empty line's
    mut k: i64 = 0;
    if[explicit > 0] {
        set k = indent + explicit;
        if[indent < 0] {
            set k = explicit;
        };
    } else {
        mut p             = c.pos;
        mut maxblank: i64 = 0;
        mut found         = false;
        limit[p < n] {
            mut sp: i64 = 0;
            limit[p + sp < n && src[p + sp] == 32][sp += 1] {};
            if[p + sp < n && src[p + sp] == 9 && sp <= indent] {
                return d.fail[document::E_INDENT, p + sp];
            };
            if[p + sp < n && !is_break[src[p + sp]]] {
                set k     = sp;
                set found = true;
                break;
            };
            if[sp > maxblank] {
                set maxblank = sp;
            };
            set p += sp;
            if[p >= n] {
                break;
            };
            if[src[p] == 13 && p + 1 < n && src[p + 1] == 10] {
                set p += 1;
            };
            set p += 1;
        };
        if[k <= indent] {
            set k = indent + 1;
        };
        if[k < 1 && indent < 0] {
            set k = 0;
        };
        if[found && maxblank > k] {
            return d.fail[document::E_INDENT, at];
        };
    };
    expr start       = d.mark[];
    mut pending: i64 = 0;     // line breaks not yet written
    mut have_text    = false;
    mut prev_more    = false; // previous text line more-indented (folded)
    limit[c.pos < n] {
        expr ls     = c.pos;
        mut sp: i64 = 0;
        limit[ls + sp < n && src[ls + sp] == 32 && sp < k][sp += 1] {};
        expr p = ls + sp;
        if[sp == k && doc_marker[src, ls] && k == 0] {
            break;
        };
        if[!have_text && p < n && src[p] == 32] {
            // spaces only, before any content: an empty line
            mut q = p;
            limit[q < n && src[q] == 32][q += 1] {};
            if[q >= n || is_break[src[q]]] {
                set c.pos = q;
                set pending += 1;
                if[q < n] {
                    eat_break[src, c];
                    continue;
                };
                break;
            };
        };
        if[p >= n || is_break[src[p]]] {
            // an empty (or under-indented blank) line
            set c.pos = p;
            if[p >= n] {
                break;
            };
            eat_break[src, c];
            set pending += 1;
            continue;
        };
        if[sp < k] {
            // less indented content: the scalar ended (only spaces were consumed for a blank)
            if[yaml_ws[src[p]]] {
                // a tab-led line counts as blank only if it is all whitespace
                mut q = p;
                limit[q < n && yaml_ws[src[q]]][q += 1] {};
                if[q >= n || is_break[src[q]]] {
                    set c.pos = q;
                    if[q < n] {
                        eat_break[src, c];
                        set pending += 1;
                        continue;
                    };
                    break;
                };
            };
            set c.pos = ls;
            break;
        };
        if[k == 0 && doc_marker[src, ls]] {
            set c.pos = ls;
            break;
        };
        // a content line: src[p ..= end of line]
        expr more = yaml_ws[src[p]];
        if[have_text] {
            if[folded && !more && !prev_more] {
                if[pending == 1] {
                    d.push_byte[32]?;
                } else {
                    push_n[d, 10, pending - 1]?;
                };
            } else {
                push_n[d, 10, pending]?;
            };
        } else {
            push_n[d, 10, pending]?;
        };
        set pending = 0;
        set c.pos   = p;
        limit[c.pos < n && !is_break[src[c.pos]]][c.pos += 1] {
            d.push_byte[src[c.pos]]?;
        };
        set have_text = true;
        set prev_more = more;
        set pending   = 1;
        if[c.pos < n] {
            eat_break[src, c];
        };
    };
    // chomping
    if[chomp == 1] {
        push_n[d, 10, pending]?;
    } else if[chomp == 0 && have_text && pending > 0] {
        d.push_byte[10]?;
    };
    return Ok[start];
}

// ---- scalar resolution (core schema) ---------------------------------------------------------

private func all_digits[s: str, beg: i64, radix: i64] return[bool] {
    if[beg >= s.len as i64] {
        return false;
    };
    over[i = beg until s.len as i64] {
        expr h = document::hex_value[s[i]];
        if[h < 0 || h >= radix] {
            return false;
        };
    };
    return true;
}

private func is_float_text[s: str] return[bool] {
    expr n     = s.len as i64;
    mut i: i64 = 0;
    if[n > 0 && (s[0] == 45 || s[0] == 43)] {
        set i = 1;
    };
    mut digits: i64 = 0;
    limit[i < n && s[i] >= 48 && s[i] <= 57][i += 1] {
        set digits += 1;
    };
    if[i < n && s[i] == 46] {
        set i += 1;
        limit[i < n && s[i] >= 48 && s[i] <= 57][i += 1] {
            set digits += 1;
        };
    };
    if[digits == 0] {
        return false;
    };
    if[i < n && (s[i] == 101 || s[i] == 69)] {
        set i += 1;
        if[i < n && (s[i] == 45 || s[i] == 43)] {
            set i += 1;
        };
        mut ed: i64 = 0;
        limit[i < n && s[i] >= 48 && s[i] <= 57][i += 1] {
            set ed += 1;
        };
        if[ed == 0] {
            return false;
        };
    };
    return i == n;
}

// -1 when the number is more than an i64 holds
private func radix_value[s: str, beg: i64, radix: i64] return[i64] {
    mut v: i64 = 0;
    over[i = beg until s.len as i64] {
        expr digit = document::hex_value[s[i]] as i64;
        if[v > (0x7fffffffffffffff - digit) / radix] { return -1; };
        set v = v * radix + digit;
    };
    return v;
}

// a node for the scalar text at pool [off, off+len), typed by tag / schema
private func scalar_node[
    d: document::document,
    st: state,
    off: i64,
    len: i64,
    plain_style: bool,
] return[i64!document::FormatError] {
    expr tag      = d.pool_str[st.tag_off, st.tag_len];
    mut want: i64 = NONE;
    if[st.tag_len > 0] {
        if[strings::equal[tag, "!!str"] || strings::equal[tag, "!"] || strings::ends_with[tag, ":str"] || strings::ends_with[tag, ":str>"]] {
            set want = document::STRING;
        } else if[strings::equal[tag, "!!int"] || strings::ends_with[tag, ":int>"]] {
            set want = document::INT;
        } else if[strings::equal[tag, "!!float"] || strings::ends_with[tag, ":float>"]] {
            set want = document::FLOAT;
        } else if[strings::equal[tag, "!!bool"] || strings::ends_with[tag, ":bool>"]] {
            set want = document::BOOL;
        } else if[strings::equal[tag, "!!null"] || strings::ends_with[tag, ":null>"]] {
            set want = document::NULL;
        } else {
            set want = document::STRING;
        };
    } else if[!plain_style] {
        set want = document::STRING;
    };
    expr s = d.pool_str[off, len];
    if[want == document::STRING] {
        return d.add[document::STRING, off, len];
    };
    if[(want == NONE || want == document::NULL) && (len == 0 || strings::equal[s, "~"] || strings::equal[s, "null"] || strings::equal[s, "Null"] || strings::equal[s, "NULL"])] {
        return d.add_null[];
    };
    if[want == NONE || want == document::BOOL] {
        if[strings::equal[s, "true"] || strings::equal[s, "True"] || strings::equal[s, "TRUE"]] {
            return d.add_bool[true];
        };
        if[strings::equal[s, "false"] || strings::equal[s, "False"] || strings::equal[s, "FALSE"]] {
            return d.add_bool[false];
        };
    };
    if[want == NONE || want == document::INT] {
        if[len > 2 && s[0] == 48 && s[1] == 111 && all_digits[s, 2, 8]] {
            expr v = radix_value[s, 2, 8];
            if[v >= 0] { return d.add_int[v]; };
        };
        if[len > 2 && s[0] == 48 && s[1] == 120 && all_digits[s, 2, 16]] {
            expr v = radix_value[s, 2, 16];
            if[v >= 0] { return d.add_int[v]; };
        };
        mut beg: i64 = 0;
        if[len > 1 && (s[0] == 45 || s[0] == 43)] {
            set beg = 1;
        };
        if[all_digits[s, beg, 10]] {
            match strings::parse_i64[s] {
                Ok[v] => { return d.add_int[v]; },
                Err[e] => {},
            };
        };
    };
    if[want == NONE || want == document::FLOAT || want == document::INT] {
        mut body = s;
        mut neg  = false;
        if[len > 1 && (s[0] == 45 || s[0] == 43)] {
            set neg  = s[0] == 45;
            set body = s[1 until s.len];
        };
        if[strings::equal[body, ".inf"] || strings::equal[body, ".Inf"] || strings::equal[body, ".INF"]] {
            if[neg] {
                return d.add_float[0.0 - 1.0 / 0.0];
            };
            return d.add_float[1.0 / 0.0];
        };
        if[strings::equal[s, ".nan"] || strings::equal[s, ".NaN"] || strings::equal[s, ".NAN"]] {
            return d.add_float[0.0 / 0.0];
        };
        if[is_float_text[s]] {
            match document::parse_float[s, false] {
                Ok[f] => { return d.add_float[f]; },
                Err[e] => {},
            };
        };
    };
    return d.add[document::STRING, off, len];
}

// ---- properties, anchors, aliases ------------------------------------------------------------

private func clear_props[st: state] {
    set st.anchor_len = 0;
    set st.tag_len    = 0;
}

// & anchors and ! tags at the cursor (any order, separated by blanks,
// possibly across lines in block context)
private func properties[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[bool!document::FormatError] {
    expr n    = src.len as i64;
    mut found = false;
    over[k = 0 until 2] {
        if[c.pos < n && (src[c.pos] == 38 || src[c.pos] == 33)] {
            expr is_anchor = src[c.pos] == 38;
            if[is_anchor && st.anchor_len > 0] {
                return bfail[d, document::E_CHAR, c.pos];
            };
            if[!is_anchor && st.tag_len > 0] {
                return bfail[d, document::E_CHAR, c.pos];
            };
            expr beg = c.pos;
            if[is_anchor] {
                set c.pos += 1;
            };
            if[!is_anchor && c.pos + 1 < n && src[c.pos + 1] == 60] {
                // verbatim tag !<...>
                limit[c.pos < n && src[c.pos] != 62 && !is_break[src[c.pos]]][c.pos += 1] {};
                if[c.pos < n && src[c.pos] == 62] {
                    set c.pos += 1;
                };
            } else {
                limit[c.pos < n && !blank_at[
                    src,
                    c.pos,
                ] && !(is_anchor && is_flow_ind[src[c.pos]]) && !(!is_anchor && (src[c.pos] == 44 || src[c.pos] == 91 || src[c.pos] == 93 || src[c.pos] == 123 || src[c.pos] == 125))][c.pos += 1] {};
            };
            if[is_anchor && c.pos == beg + 1] {
                return bfail[d, document::E_CHAR, beg];
            };
            if[!is_anchor && !named_handle_ok[d, src, st, beg, c.pos]] {
                return bfail[d, document::E_TAG, beg];
            };
            expr off = d.push_str[src[beg until c.pos]]?;
            if[is_anchor] {
                set st.anchor_off = off + 1;
                set st.anchor_len = c.pos - beg - 1;
            } else {
                set st.tag_off = off;
                set st.tag_len = c.pos - beg;
            };
            set found = true;
            skip_ws[src, c];
        };
    };
    return Ok[found];
}

// a "!name!suffix" tag must use a handle declared by %TAG
private func named_handle_ok[d: document::document, src: str, st: state, beg: i64, end: i64] return[bool] {
    if[end - beg < 3 || src[beg + 1] == 33 || src[beg + 1] == 60] {
        return true;
    };
    mut i = beg + 1;
    limit[i < end && src[i] != 33][i += 1] {};
    if[i >= end] {
        return true;
    };
    expr handle = src[beg until i + 1];
    mut k: i64  = 0;
    limit[k < st.handles.count[]][k += 2] {
        if[strings::equal[d.pool_str[st.handles.get[k], st.handles.get[k + 1]], handle]] {
            return true;
        };
    };
    return false;
}

private func remember[
    d: document::document,
    st: state,
    off: i64,
    len: i64,
    node: i64,
] return[i64!document::FormatError] {
    if[len == 0] {
        return Ok[node];
    };
    match st.anchors.push[off] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, 0]; }, };
    match st.anchors.push[len] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, 0]; }, };
    match st.anchors.push[node] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, 0]; }, };
    return Ok[node];
}

private func clone[d: document::document, n: i64] return[i64!document::FormatError] {
    expr k = d.kind[n];
    if[k == document::ARRAY || k == document::TABLE] {
        expr m = d.add[k, 0, 0]?;
        mut ch = d.first[n];
        limit[ch != NONE] {
            expr cc = clone[d, ch]?;
            if[k == document::TABLE] {
                expr x = d.nodes.get[ch];
                d.append_keyed[m, x.koff, x.klen, cc];
            } else {
                d.append[m, cc];
            };
            set ch = d.next[ch];
        };
        return Ok[m];
    };
    expr x = d.nodes.get[n];
    return d.add[x.kind, x.a, x.b];
}

private func find_anchor[d: document::document, st: state, name: str] return[i64] {
    mut i = st.anchors.count[] - 3;
    limit[i >= 0][i -= 3] {
        if[strings::equal[d.pool_str[st.anchors.get[i], st.anchors.get[i + 1]], name]] {
            return st.anchors.get[i + 2];
        };
    };
    return NONE;
}

private func alias[d: document::document, src: str, c: document::cursor, st: state] return[i64!document::FormatError] {
    expr n  = src.len as i64;
    expr at = c.pos;
    set c.pos += 1;
    expr beg = c.pos;
    limit[c.pos < n && !blank_at[src, c.pos] && !is_flow_ind[src[c.pos]]][c.pos += 1] {};
    expr name = src[beg until c.pos];
    if[name.len == 0] {
        return d.fail[document::E_CHAR, at];
    };
    expr found = find_anchor[d, st, name];
    if[found != NONE] {
        return clone[d, found];
    };
    if[name.len > 1 && name[name.len - 1] == 58] {
        expr shorter = find_anchor[d, st, name[0 until name.len - 1]];
        if[shorter != NONE] {
            set c.pos -= 1;
            return clone[d, shorter];
        };
    };
    return d.fail[document::E_ALIAS, at];
}

// ---- flow collections ------------------------------------------------------------------------

private func flow_skip[
    d: document::document,
    src: str,
    c: document::cursor,
    indent: i64,
] return[bool!document::FormatError] {
    expr before = line_start[src, c.pos];
    if[!(skip_to_content[d, src, c, true]?)] {
        return Ok[false];
    };
    if[line_start[src, c.pos] != before] {
        if[doc_marker[src, line_start[src, c.pos]]] {
            return bfail[d, document::E_CHAR, c.pos];
        };
        if[leading_spaces[src, c.pos] <= indent] {
            return bfail[d, document::E_INDENT, c.pos];
        };
    };
    return Ok[true];
}

// one flow node (scalar, alias or collection), with its properties
private func flow_node[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    indent: i64,
] return[i64!document::FormatError] {
    clear_props[st];
    properties[d, src, c, st]?;
    expr aoff = st.anchor_off;
    expr alen = st.anchor_len;
    if[!(flow_skip[d, src, c, indent]?)] {
        return d.fail[document::E_UNCLOSED, c.pos];
    };
    expr ch       = src[c.pos];
    mut node: i64 = NONE;
    if[ch == 91 || ch == 123] {
        set node = flow_collection[d, src, c, st, indent]?;
    } else if[ch == 42] {
        if[alen > 0 || st.tag_len > 0] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set node = alias[d, src, c, st]?;
    } else if[ch == 34] {
        expr off = double_quoted[d, src, c, NONE]?;
        set node = scalar_node[d, st, off, d.mark[] - off, false]?;
    } else if[ch == 39] {
        expr off = single_quoted[d, src, c, NONE]?;
        set node = scalar_node[d, st, off, d.mark[] - off, false]?;
    } else if[plain_start[src, c.pos, true]] {
        expr off = plain[d, src, c, indent, true]?;
        set node = scalar_node[d, st, off, d.mark[] - off, true]?;
    } else if[ch == 44 || ch == 93 || ch == 125 || ch == 58] {
        // empty node (after properties)
        set node = scalar_node[d, st, d.mark[], 0, true]?;
    } else {
        return d.fail[document::E_CHAR, c.pos];
    };
    return remember[d, st, aoff, alen, node];
}

// key text for a flow/block key node: (offset, length) in st.koff/klen
private func key_from_node[d: document::document, st: state, node: i64] {
    expr k         = d.kind[node];
    expr x         = d.nodes.get[node];
    set st.kscalar = true;
    if[k == document::STRING || k == document::DATETIME] {
        set st.koff = x.a;
        set st.klen = x.b;
        return;
    };
    set st.koff = 0;
    set st.klen = 0;
    if[k == document::ARRAY || k == document::TABLE || k == document::NULL] {
        set st.kscalar = false;
    };
}

private func key_text_into[d: inout document::document, st: state, node: i64] return[i64!document::FormatError] {
    expr k = d.kind[node];
    key_from_node[d, st, node];
    if[k == document::INT || k == document::FLOAT || k == document::BOOL || k == document::NULL] {
        // re-render a resolved scalar as its text
        expr start = d.mark[];
        if[k == document::BOOL] {
            if[d.as_bool[node]] {
                d.push_str["true"]?;
            } else {
                d.push_str["false"]?;
            };
        } else if[k == document::INT] {
            mut buf: array[u8, 24];
            expr bn = strings::write_i64[buf[..], d.as_int[node]];
            over[i = 0 until bn] {
                d.push_byte[buf[i]]?;
            };
        } else if[k == document::FLOAT] {
            mut buf: array[u8, 40];
            expr bn = document::format_float[buf[..], d.as_float[node]];
            over[i = 0 until bn] {
                d.push_byte[buf[i]]?;
            };
        };
        set st.koff = start;
        set st.klen = d.mark[] - start;
    };
    return Ok[0];
}

// a raw scalar key's original text for plain keys (so "1" stays "1")
private func put_entry[
    d: document::document,
    st: state,
    map: i64,
    koff: i64,
    klen: i64,
    kscalar: bool,
    v: i64,
    at: i64,
] return[i64!document::FormatError] {
    if[kscalar] {
        expr key = d.pool_str[koff, klen];
        mut ch   = d.first[map];
        limit[ch != NONE] {
            expr x = d.nodes.get[ch];
            if[(x.flags & F_COMPLEX_KEY) == 0 && strings::equal[d.pool_str[x.koff, x.klen], key]] {
                return d.fail[document::E_DUPLICATE, at];
            };
            set ch = d.next[ch];
        };
    };
    d.append_keyed[map, koff, klen, v];
    if[!kscalar] {
        d.set_flags[v, d.flags[v] | F_COMPLEX_KEY];
    };
    return Ok[v];
}

private func flow_collection[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    indent: i64,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    expr is_map   = src[c.pos] == 123;
    mut close: u8 = 93;
    if[is_map] {
        set close = 125;
    };
    expr open_at = c.pos;
    set c.pos += 1;
    mut coll: i64 = NONE;
    if[is_map] {
        set coll = d.add_table[]?;
    } else {
        set coll = d.add_array[]?;
    };
    limit {
        if[!(flow_skip[d, src, c, indent]?)] {
            return d.fail[document::E_UNCLOSED, open_at];
        };
        if[src[c.pos] == close] {
            set c.pos += 1;
            set c.depth -= 1;
            return Ok[coll];
        };
        if[src[c.pos] == 44] {
            return d.fail[document::E_CHAR, c.pos];
        };
        expr entry_at = c.pos;
        mut explicit  = false;
        if[src[c.pos] == 63 && blank_at[src, c.pos + 1]] {
            set explicit = true;
            set c.pos += 1;
            flow_skip[d, src, c, indent]?;
        };
        // the entry's first node (a key if a ':' follows)
        mut first: i64 = NONE;
        if[c.pos < n && (src[c.pos] == 58 && (blank_at[src, c.pos + 1] || is_flow_ind[src[c.pos + 1]]))] {
            // empty key
            set first = d.add_null[]?;
        } else if[explicit && c.pos < n && (src[c.pos] == 44 || src[c.pos] == close)] {
            set first = d.add_null[]?;
        } else {
            set first = flow_node[d, src, c, st, indent]?;
        };
        expr first_line = line_start[src, entry_at];
        if[!(flow_skip[d, src, c, indent]?)] {
            return d.fail[document::E_UNCLOSED, open_at];
        };
        mut pair = false;
        if[src[c.pos] == 58] {
            // implicit keys must be on one line
            if[!explicit && line_start[src, c.pos] != first_line && !is_map] {
                return d.fail[document::E_CHAR, c.pos];
            };
            set pair = true;
            set c.pos += 1;
        };
        if[pair || explicit || is_map] {
            mut v: i64 = NONE;
            if[pair] {
                flow_skip[d, src, c, indent]?;
                if[c.pos < n && (src[c.pos] == 44 || src[c.pos] == close)] {
                    set v = d.add_null[]?;
                } else {
                    set v = flow_node[d, src, c, st, indent]?;
                };
            } else {
                set v = d.add_null[]?;
            };
            key_text_into[d, st, first]?;
            if[is_map] {
                put_entry[d, st, coll, st.koff, st.klen, st.kscalar, v, entry_at]?;
            } else {
                // [k: v] is a sequence entry holding a one-pair mapping
                expr m = d.add_table[]?;
                put_entry[d, st, m, st.koff, st.klen, st.kscalar, v, entry_at]?;
                d.append[coll, m];
            };
        } else {
            d.append[coll, first];
        };
        if[!(flow_skip[d, src, c, indent]?)] {
            return d.fail[document::E_UNCLOSED, open_at];
        };
        if[src[c.pos] == 44] {
            set c.pos += 1;
        } else if[src[c.pos] != close] {
            return d.fail[document::E_CHAR, c.pos];
        };
    };
    return Ok[coll];
}

// ---- block collections -----------------------------------------------------------------------

// a "- " entry indicator at pos
private func seq_indicator[src: str, pos: i64] return[bool] {
    return pos < src.len as i64 && src[pos] == 45 && blank_at[src, pos + 1];
}

private func key_indicator[src: str, pos: i64] return[bool] {
    return pos < src.len as i64 && src[pos] == 63 && blank_at[src, pos + 1];
}

private func value_indicator[src: str, pos: i64] return[bool] {
    return pos < src.len as i64 && src[pos] == 58 && blank_at[src, pos + 1];
}

// The next block node. `indent` is the parent's indentation: content on
// later lines must be deeper, except a sequence directly under a mapping
// key when seq_at_parent. ctx says what may appear on the current line.
private func block_node[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    indent: i64,
    ctx: i64,
    seq_at_parent: bool,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    clear_props[st];
    expr ws_from = c.pos;
    skip_ws[src, c];
    mut same_line = c.pos < n && !is_break[src[c.pos]] && src[c.pos] != 35;
    if[same_line && ctx != CTX_BLOCK && (seq_indicator[src, c.pos] || key_indicator[src, c.pos] || implicit_key_ahead[src, c.pos])] {
        over[i = ws_from until c.pos] {
            if[src[i] == 9] {
                return d.fail[document::E_INDENT, i];
            };
        };
    };
    if[!same_line] {
        if[!(skip_to_content[d, src, c, false]?) || doc_marker[src, c.pos]] {
            return scalar_node[d, st, d.mark[], 0, true];
        };
        expr col = column[src, c.pos];
        if[col < indent || (col == indent && !(seq_at_parent && seq_indicator[src, c.pos]))] {
            return scalar_node[d, st, d.mark[], 0, true];
        };
    };
    // properties
    expr props_at = c.pos;
    properties[d, src, c, st]?;
    mut aoff           = st.anchor_off;
    mut alen           = st.anchor_len;
    mut props_own_line = false;
    if[c.pos > props_at] {
        skip_ws[src, c];
        if[c.pos >= n || is_break[src[c.pos]] || src[c.pos] == 35] {
            // properties alone on their line: they belong to the node below
            set props_own_line = true;
            if[!(skip_to_content[d, src, c, false]?) || doc_marker[src, c.pos]] {
                expr e = scalar_node[d, st, d.mark[], 0, true]?;
                return remember[d, st, aoff, alen, e];
            };
            // more properties on the following line
            if[(src[c.pos] == 38 || src[c.pos] == 33) && column[src, c.pos] > indent && !implicit_key_ahead[src, c.pos]] {
                properties[d, src, c, st]?;
                set aoff = st.anchor_off;
                set alen = st.anchor_len;
                skip_ws[src, c];
                if[c.pos < n && !is_break[src[c.pos]] && src[c.pos] != 35] {
                    // node content follows on that line
                } else if[!(skip_to_content[d, src, c, false]?) || doc_marker[src, c.pos]] {
                    expr e = scalar_node[d, st, d.mark[], 0, true]?;
                    return remember[d, st, aoff, alen, e];
                };
            };
            expr col = column[src, c.pos];
            if[col < indent || (col == indent && !(seq_at_parent && seq_indicator[src, c.pos]))] {
                expr e = scalar_node[d, st, d.mark[], 0, true]?;
                return remember[d, st, aoff, alen, e];
            };
            set same_line = false;
        };
    };
    expr p        = c.pos;
    expr col      = column[src, p];
    expr ch       = src[p];
    mut node: i64 = NONE;
    if[seq_indicator[src, p]] {
        if[same_line && ctx == CTX_INLINE] {
            return d.fail[document::E_CHAR, p];
        };
        if[c.pos > props_at && !props_own_line] {
            return d.fail[document::E_CHAR, p];
        };
        set node = block_sequence[d, src, c, st, col]?;
    } else if[key_indicator[src, p] || (ch != 124 && ch != 62 && implicit_key_ahead[src, p])] {
        if[same_line && ctx == CTX_INLINE] {
            return d.fail[document::E_CHAR, p];
        };
        if[c.pos > props_at && !props_own_line] {
            // properties on the key's line belong to the first key
            set c.pos = props_at;
            set aoff  = 0;
            set alen  = 0;
            set node  = block_mapping[d, src, c, st, column[src, props_at]]?;
            return Ok[node];
        };
        set node = block_mapping[d, src, c, st, col]?;
    } else if[ch == 124 || ch == 62] {
        expr off = block_scalar[d, src, c, indent]?;
        // block scalars are never plain
        set node = scalar_node[d, st, off, d.mark[] - off, false]?;
    } else if[ch == 91 || ch == 123] {
        set node = flow_collection[d, src, c, st, indent]?;
    } else if[ch == 42] {
        if[alen > 0 || st.tag_len > 0] {
            return d.fail[document::E_CHAR, p];
        };
        set node = alias[d, src, c, st]?;
    } else if[ch == 34] {
        expr off = double_quoted[d, src, c, indent]?;
        set node = scalar_node[d, st, off, d.mark[] - off, false]?;
    } else if[ch == 39] {
        expr off = single_quoted[d, src, c, indent]?;
        set node = scalar_node[d, st, off, d.mark[] - off, false]?;
    } else if[plain_start[src, p, false]] {
        expr off = plain[d, src, c, indent, false]?;
        set node = scalar_node[d, st, off, d.mark[] - off, true]?;
    } else {
        return d.fail[document::E_CHAR, p];
    };
    return remember[d, st, aoff, alen, node];
}

// after an entry: the next content's column, or -1 at the end / a document marker
private func next_entry[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    if[c.pos < src.len as i64 && column[src, c.pos] == 0 && c.pos > 0 && !at_line_content[src, c.pos]] {
        // a block scalar stopped at the start of a line
        if[!(skip_to_content[d, src, c, false]?) || doc_marker[src, c.pos]] {
            return Ok[NONE];
        };
        return Ok[column[src, c.pos]];
    };
    if[at_line_content[src, c.pos]] {
        // a nested block already moved to the next line's content
        if[doc_marker[src, c.pos]] {
            return Ok[NONE];
        };
        return Ok[column[src, c.pos]];
    };
    skip_ws[src, c];
    if[c.pos < src.len as i64 && !is_break[src[c.pos]] && src[c.pos] != 35] {
        // more content on the line that ended the entry
        return d.fail[document::E_CHAR, c.pos];
    };
    if[!(skip_to_content[d, src, c, false]?) || doc_marker[src, c.pos]] {
        return Ok[NONE];
    };
    return Ok[column[src, c.pos]];
}

private func block_sequence[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    col: i64,
] return[i64!document::FormatError] {
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    expr seq = d.add_array[]?;
    limit {
        set c.pos += 1;
        expr v = block_node[d, src, c, st, col, CTX_COMPACT, false]?;
        d.append[seq, v];
        expr nc = next_entry[d, src, c]?;
        if[nc < col] {
            break;
        };
        if[nc > col] {
            return d.fail[document::E_INDENT, c.pos];
        };
        if[!seq_indicator[src, c.pos]] {
            // a mapping key at this column ends a sequence under a key
            break;
        };
    };
    set c.depth -= 1;
    return Ok[seq];
}

// one implicit (single-line) key at the cursor into st.koff/klen/kscalar
private func implicit_key[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    col: i64,
] return[i64!document::FormatError] {
    clear_props[st];
    properties[d, src, c, st]?;
    expr aoff     = st.anchor_off;
    expr alen     = st.anchor_len;
    expr ch       = src[c.pos];
    expr line     = line_start[src, c.pos];
    mut node: i64 = NONE;
    if[value_indicator[src, c.pos]] {
        set node = scalar_node[d, st, d.mark[], 0, true]?;
    } else if[ch == 42] {
        if[alen > 0 || st.tag_len > 0] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set node = alias[d, src, c, st]?;
    } else if[ch == 34] {
        expr off = double_quoted[d, src, c, col]?;
        set node = d.add[document::STRING, off, d.mark[] - off]?;
    } else if[ch == 39] {
        expr off = single_quoted[d, src, c, col]?;
        set node = d.add[document::STRING, off, d.mark[] - off]?;
    } else if[ch == 91 || ch == 123] {
        set node = flow_collection[d, src, c, st, col]?;
    } else if[plain_start[src, c.pos, false]] {
        // keys are not resolved: their text is the key
        expr beg = c.pos;
        expr end = plain_line[d, src, c, false]?;
        expr off = d.push_str[src[beg until end]]?;
        set node = d.add[document::STRING, off, end - beg]?;
    } else {
        return d.fail[document::E_CHAR, c.pos];
    };
    remember[d, st, aoff, alen, node]?;
    if[line_start[src, c.pos] != line] {
        return d.fail[document::E_KEY, c.pos];
    };
    skip_ws[src, c];
    if[!value_indicator[src, c.pos]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos += 1;
    key_text_into[d, st, node]?;
    return Ok[node];
}

private func block_mapping[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    col: i64,
] return[i64!document::FormatError] {
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    expr map = d.add_table[]?;
    limit {
        expr entry_at = c.pos;
        mut koff: i64 = 0;
        mut klen: i64 = 0;
        mut kscalar   = true;
        mut v: i64    = NONE;
        if[key_indicator[src, c.pos]] {
            set c.pos += 1;
            expr kn = block_node[d, src, c, st, col, CTX_COMPACT, true]?;
            key_text_into[d, st, kn]?;
            set koff    = st.koff;
            set klen    = st.klen;
            set kscalar = st.kscalar;
            expr nc     = next_entry[d, src, c]?;
            if[nc != col || !value_indicator[src, c.pos]] {
                set v = d.add_null[]?;
                put_entry[d, st, map, koff, klen, kscalar, v, entry_at]?;
                if[nc < col] {
                    break;
                };
                if[nc > col] {
                    return d.fail[document::E_INDENT, c.pos];
                };
                continue;
            };
            set c.pos += 1;
            set v = block_node[d, src, c, st, col, CTX_COMPACT, true]?;
        } else {
            implicit_key[d, src, c, st, col]?;
            set koff    = st.koff;
            set klen    = st.klen;
            set kscalar = st.kscalar;
            set v       = block_node[d, src, c, st, col, CTX_INLINE, true]?;
        };
        put_entry[d, st, map, koff, klen, kscalar, v, entry_at]?;
        expr nc = next_entry[d, src, c]?;
        if[nc < col] {
            break;
        };
        if[nc > col] {
            return d.fail[document::E_INDENT, c.pos];
        };
        if[seq_indicator[src, c.pos]] {
            return d.fail[document::E_CHAR, c.pos];
        };
    };
    set c.depth -= 1;
    return Ok[map];
}

// ---- documents -------------------------------------------------------------------------------

// the blank-separated word at the cursor
private func word_end[src: str, i0: i64] return[i64] {
    mut i = i0;
    limit[!blank_at[src, i]][i += 1] {};
    return i;
}

// %YAML major.minor, %TAG !handle! prefix, or a reserved directive
private func directive[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n  = src.len as i64;
    expr at = c.pos;
    set c.pos += 1;
    expr name_end = word_end[src, c.pos];
    expr name     = src[c.pos until name_end];
    set c.pos     = name_end;
    if[strings::equal[name, "YAML"]] {
        if[st.yaml_seen] {
            return d.fail[document::E_DUPLICATE, at];
        };
        set st.yaml_seen = true;
        skip_ws[src, c];
        expr v_end = word_end[src, c.pos];
        expr v     = src[c.pos until v_end];
        expr dot   = strings::find_byte[v, 46];
        if[dot <= 0 || dot == v.len as i64 - 1 || !all_digits[v[0 until dot], 0, 10] || !all_digits[v, dot + 1, 10]] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos = v_end;
    } else if[strings::equal[name, "TAG"]] {
        skip_ws[src, c];
        expr h_end  = word_end[src, c.pos];
        expr handle = src[c.pos until h_end];
        if[handle.len == 0 || handle[0] != 33 || handle[handle.len - 1] != 33] {
            return d.fail[document::E_CHAR, c.pos];
        };
        expr off = d.push_str[handle]?;
        match st.handles.push[off] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, at]; }, };
        match st.handles.push[handle.len as i64] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, at]; }, };
        set c.pos = h_end;
        skip_ws[src, c];
        expr p_end = word_end[src, c.pos];
        if[p_end == c.pos] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos = p_end;
    } else {
        // reserved directives: ignored with their parameters
        limit[c.pos < n && !is_break[src[c.pos]] && !(src[c.pos] == 35 && yaml_ws[src[c.pos - 1]])][c.pos += 1] {};
    };
    // only a comment may follow
    skip_ws[src, c];
    if[c.pos < n && !is_break[src[c.pos]]] {
        if[src[c.pos] != 35 || !yaml_ws[src[c.pos - 1]]] {
            return d.fail[document::E_CHAR, c.pos];
        };
        skip_comment_to_eol[src, c];
    };
    return Ok[0];
}

// directives, "---", the root node, "..."; NONE when the stream is done
private func document_node[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    first: bool,
] return[i64!document::FormatError] {
    expr n            = src.len as i64;
    mut saw_directive = false;
    limit {
        if[!(skip_to_content[d, src, c, false]?)] {
            if[saw_directive] {
                return d.fail[document::E_END, c.pos];
            };
            return Ok[NONE];
        };
        if[src[c.pos] == 37 && column[src, c.pos] == 0] {
            if[!saw_directive] {
                st.handles.clear[];
            };
            set saw_directive = true;
            directive[d, src, c, st]?;
            continue;
        };
        if[doc_marker[src, c.pos] && src[c.pos] == 46] {
            if[saw_directive] {
                return d.fail[document::E_CHAR, c.pos];
            };
            set c.pos += 3;
            continue;
        };
        break;
    };
    if[!saw_directive] {
        st.handles.clear[];
    };
    set st.yaml_seen = false;
    mut explicit     = false;
    if[doc_marker[src, c.pos] && src[c.pos] == 45] {
        set explicit = true;
        set c.pos += 3;
    } else if[saw_directive] {
        return d.fail[document::E_CHAR, c.pos];
    } else if[!first] {
        // a second document needs "---" (or the previous one an end marker)
    };
    mut rctx = CTX_BLOCK;
    if[explicit] {
        set rctx = CTX_INLINE;
    };
    expr root = block_node[d, src, c, st, NONE, rctx, false]?;
    // after the root: the end, or a marker
    mut more = at_line_content[src, c.pos];
    if[!more && c.pos < n && c.pos > 0 && column[src, c.pos] == 0] {
        set more = skip_to_content[d, src, c, false]?;
    } else if[!more] {
        skip_ws[src, c];
        if[c.pos < n && !is_break[src[c.pos]] && src[c.pos] != 35] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set more = skip_to_content[d, src, c, false]?;
    };
    if[more] {
        if[!doc_marker[src, c.pos]] {
            return d.fail[document::E_CHAR, c.pos];
        };
        if[src[c.pos] == 46] {
            set c.pos += 3;
            skip_ws[src, c];
            if[c.pos < n && !is_break[src[c.pos]] && src[c.pos] != 35] {
                return d.fail[document::E_CHAR, c.pos];
            };
        };
    };
    return Ok[root];
}

private func state_new[a: allocator::allocator] return[state] {
    return state[
        anchors = vector_new[i64][a],
        handles = vector_new[i64][a],
        anchor_off = 0,
        anchor_len = 0,
        tag_off = 0,
        tag_len = 0,
        koff = 0,
        klen = 0,
        kscalar = true,
        plain = false,
        yaml_seen = false,
    ];
}

private func bom[src: str, c: document::cursor] {
    if[src.len >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF] {
        set c.pos = 3;
    };
}

// Every document of a YAML stream, as an ARRAY node (possibly empty).
func parse_stream[d: inout document::document, src: str, a: allocator::allocator] return[i64!document::FormatError] {
    mut c = document::cursor_new[];
    bom[src, c];
    mut st = state_new[a];
    expr r = stream_into[d, src, c, st];
    st.anchors.deinit[];
    st.handles.deinit[];
    return r;
}

private func stream_into[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr docs = d.add_array[]?;
    mut first = true;
    limit {
        // anchors do not cross documents
        st.anchors.clear[];
        expr root = document_node[d, src, c, st, first]?;
        if[root == NONE] {
            return Ok[docs];
        };
        d.append[docs, root];
        set first = false;
    };
    return Ok[docs];
}

// A YAML text holding at most one document; its root (null when empty).
// Use parse_stream for multi-document streams.
func parse[d: inout document::document, src: str, a: allocator::allocator] return[i64!document::FormatError] {
    expr docs  = parse_stream[d, src, a]?;
    expr count = d.len[docs];
    if[count == 0] {
        return d.add_null[];
    };
    if[count > 1] {
        return d.fail[document::E_TRAILING, d.err_offset];
    };
    return Ok[d.first[docs]];
}

/*
 * ---- writing ---------------------------------------------------------------------------------
 *
 * yaml::write[d, n, w] writes a node as one block-style YAML document;
 * write_stream writes an ARRAY of documents, each after "---". Strings are
 * plain when that reads back as the same string under the core schema
 * (and YAML 1.1's yes/no/on/off), else double-quoted. Floats use .inf /
 * -.inf / .nan; DATETIMEs are written as quoted strings. Empty collections
 * are {} and []. Parsing the output gives back the same tree (checked over
 * the yaml-test-suite's valid cases).
 */

private func hexd[v: i64] return[u8] {
    return "0123456789ABCDEF"[v & 15];
}

// would s read back as this same string if written plain?
private func plain_ok[s: str] return[bool] {
    expr n = s.len as i64;
    if[n == 0] {
        return false;
    };
    expr c0 = s[0];
    if[strings::find_byte["-?:,[]{}#&*!|>'\"%@` \t+.~", c0] >= 0 || (c0 >= 48 && c0 <= 57)] {
        return false;
    };
    if[yaml_ws[s[n - 1]] || s[n - 1] == 58] {
        return false;
    };
    over[i = 0 until n] {
        expr ch = s[i];
        if[ch < 32 || ch == 127] {
            return false;
        };
        if[ch == 58 && i + 1 < n && yaml_ws[s[i + 1]]] {
            return false;
        };
        if[ch == 35 && i > 0 && yaml_ws[s[i - 1]]] {
            return false;
        };
        if[ch >= 0x80 && ch < 0xC2] {
            // a stray continuation byte or a C1 control's lead: quote
            return false;
        };
    };
    expr words: array[str, 7] = ["null", "true", "false", "yes", "no", "on", "off"];
    over[i = 0 until 7] {
        if[strings::equal_fold[s, words[i]]] {
            return false;
        };
    };
    return true;
}

// a double-quoted scalar
func write_quoted[w: writer::writer, s: str] return[i64!errors::CoreError] {
    w.write_byte[34]?;
    mut run: i64 = 0;
    mut i: i64   = 0;
    expr n       = s.len as i64;
    limit[i < n] {
        expr ch    = s[i];
        mut k: i64 = 1;
        mut esc    = ch < 32 || ch == 34 || ch == 92 || ch == 127;
        if[ch >= 0x80] {
            set k   = document::utf8_len_at[s, i];
            expr cp = document::utf8_decode[s, i];
            // C1 controls, NEL, line/paragraph separators, BOM: escaped
            if[k == 0 || (cp >= 0x80 && cp <= 0x9F) || cp == 0x2028 || cp == 0x2029 || cp == 0xFEFF] {
                set esc = true;
                if[k == 0] {
                    set k = 1;
                };
            };
        };
        if[esc] {
            if[i > run] {
                w.write_str[s[run until i]]?;
            };
            if[ch == 34] { w.write_str["\\\""]?; }
            else if[ch == 92] { w.write_str["\\\\"]?; }
            else if[ch == 10] { w.write_str["\\n"]?; }
            else if[ch == 9] { w.write_str["\\t"]?; }
            else if[ch == 13] { w.write_str["\\r"]?; }
            else if[ch == 0] { w.write_str["\\0"]?; }
            else if[ch < 128 || k == 1] {
                w.write_str["\\x"]?;
                w.write_byte[hexd[(ch >> 4) as i64]]?;
                w.write_byte[hexd[(ch & 15) as i64]]?;
            } else {
                expr cp = document::utf8_decode[s, i];
                w.write_str["\\u"]?;
                w.write_byte[hexd[cp >> 12]]?;
                w.write_byte[hexd[cp >> 8]]?;
                w.write_byte[hexd[cp >> 4]]?;
                w.write_byte[hexd[cp]]?;
            };
            set run = i + k;
        };
        set i += k;
    };
    if[n > run] {
        w.write_str[s[run until s.len]]?;
    };
    return w.write_byte[34];
}

private func write_str_scalar[w: writer::writer, s: str] return[i64!errors::CoreError] {
    if[plain_ok[s]] {
        return w.write_str[s];
    };
    return write_quoted[w, s];
}

// scalars and empty collections fit after "key: " or "- "
private func inline_ok[d: document::document, n: i64] return[bool] {
    expr k = d.kind[n];
    return (k != document::ARRAY && k != document::TABLE) || d.len[n] == 0;
}

private func write_scalar[d: document::document, n: i64, w: writer::writer] return[i64!errors::CoreError] {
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
        return json::write_int[w, d.as_int[n]];
    };
    if[k == document::FLOAT] {
        expr f = d.as_float[n];
        if[f != f] {
            return w.write_str[".nan"];
        };
        if[f - f != 0.0] {
            if[f > 0.0] {
                return w.write_str[".inf"];
            };
            return w.write_str["-.inf"];
        };
        return json::write_float[w, f];
    };
    if[k == document::STRING] {
        return write_str_scalar[w, d.text_of[n]];
    };
    if[k == document::DATETIME] {
        return write_quoted[w, d.text_of[n]];
    };
    if[k == document::ARRAY] {
        return w.write_str["[]"];
    };
    return w.write_str["{}"];
}

private func write_map[d: document::document, t: i64, w: writer::writer, ind: i64] return[i64!errors::CoreError] {
    mut ch = d.first[t];
    limit[ch != NONE] {
        w.repeat[32, ind]?;
        if[(d.flags[ch] & F_COMPLEX_KEY) == 0] {
            write_str_scalar[w, d.key_of[ch]]?;
        };
        w.write_byte[58]?;
        write_child[d, ch, w, ind]?;
        set ch = d.next[ch];
    };
    return Ok[0];
}

private func write_seq[d: document::document, a: i64, w: writer::writer, ind: i64] return[i64!errors::CoreError] {
    mut ch = d.first[a];
    limit[ch != NONE] {
        w.repeat[32, ind]?;
        w.write_byte[45]?;
        write_child[d, ch, w, ind]?;
        set ch = d.next[ch];
    };
    return Ok[0];
}

// after "key:" or "-": a scalar on the line, or a nested block below
private func write_child[d: document::document, n: i64, w: writer::writer, ind: i64] return[i64!errors::CoreError] {
    if[inline_ok[d, n]] {
        w.write_byte[32]?;
        write_scalar[d, n, w]?;
        return w.write_byte[10];
    };
    w.write_byte[10]?;
    if[d.kind[n] == document::TABLE] {
        return write_map[d, n, w, ind + 2];
    };
    return write_seq[d, n, w, ind + 2];
}

// node n as a YAML document (block style)
func write[d: document::document, n: i64, w: writer::writer] return[i64!errors::CoreError] {
    if[inline_ok[d, n]] {
        write_scalar[d, n, w]?;
        return w.write_byte[10];
    };
    if[d.kind[n] == document::TABLE] {
        return write_map[d, n, w, 0];
    };
    return write_seq[d, n, w, 0];
}

// an ARRAY of documents (as parse_stream gives) as a YAML stream
func write_stream[d: document::document, docs: i64, w: writer::writer] return[i64!errors::CoreError] {
    mut doc = d.first[docs];
    limit[doc != NONE] {
        w.write_str["---\n"]?;
        write[d, doc, w]?;
        set doc = d.next[doc];
    };
    return Ok[0];
}
