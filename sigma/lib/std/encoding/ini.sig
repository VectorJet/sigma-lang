/*
 * std/encoding/ini — INI files into a document tree, with inih's rules.
 *
 *   mut d = document::document_new[a];
 *   match ini::parse[d, text] {
 *       Ok[root] => { d.text_of[d.path[root, "server.port"]] ... },
 *       Err[e] => { error on line document::line_of[text, d.err_offset] },
 *   };
 *
 * INI has no standard; this follows inih (build/external/formats/inih) in its
 * default configuration, so files that work there read the same here:
 *
 *   [section]           a TABLE under the root (repeated sections merge);
 *                       the name is the text between the brackets, as is
 *   name = value        a STRING; '=' or ':' (whichever comes first)
 *   name: value         separates; name and value are trimmed
 *   ; comment           at the start of a line ('#' too), or ';' after
 *   # comment           whitespace inside a line ("a;b" keeps its ';')
 *     continued         an indented line continues the previous value,
 *                       joined with "\n"
 *
 * Keys before the first section live in the root table. Repeated keys are
 * kept in order (`get` answers the last). Every value is a STRING; INI
 * has no types. A line that is none of these, or a section without ']',
 * is an error at that line. A UTF-8 byte order mark is skipped.
 */

mode[functional];

use[std::encoding::document];

const NONE: i64 = 0 - 1;

private func is_blank[c: u8] return[bool] {
    return c == 32 || c == 9 || c == 13 || c == 11 || c == 12;
}

// [a, b) with blanks trimmed from both ends: (a, b) through the cursor-ish pair
private func trim_start[src: str, a: i64, b: i64] return[i64] {
    mut i = a;
    limit[i < b && is_blank[src[i]]][i += 1] {};
    return i;
}

private func trim_end[src: str, a: i64, b: i64] return[i64] {
    mut j = b;
    limit[j > a && is_blank[src[j - 1]]][j -= 1] {};
    return j;
}

// the end of the text before an inline comment (';' preceded by a blank)
private func before_comment[src: str, a: i64, b: i64] return[i64] {
    over[i = a until b] {
        if[src[i] == 59 && i > a && is_blank[src[i - 1]]] {
            return i;
        };
    };
    return b;
}

// Parse an INI text into d; the root TABLE.
func parse[d: document::document, src: str] return[i64!document::FormatError] {
    expr n       = src.len as i64;
    expr root    = d.add_table[]?;
    mut section  = root;
    mut last     = NONE; // the value node a continuation line extends
    mut pos: i64 = 0;
    if[n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF] {
        set pos = 3;
    };
    limit[pos < n] {
        expr ls = pos;
        mut le  = pos;
        limit[le < n && src[le] != 10][le += 1] {};
        set pos = le + 1;
        expr a  = trim_start[src, ls, le];
        expr b  = trim_end[src, a, le];
        if[a == b] {
            // a blank line ends a multi-line value
            set last = NONE;
            continue;
        };
        expr ch = src[a];
        if[ch == 59 || ch == 35] {
            continue;
        };
        if[a > ls && last != NONE] {
            // an indented line: the previous value continues
            expr e = trim_end[src, a, before_comment[src, a, b]];
            if[e > a] {
                expr x = d.nodes.get[last];
                // values are rebuilt at the end of the pool: copy, add "\n" + line
                expr start = d.mark[];
                expr old   = d.pool_str[x.a, x.b];
                d.push_str[old]?;
                d.push_byte[10]?;
                d.push_str[src[a until e]]?;
                expr nv = d.add[document::STRING, start, d.mark[] - start]?;
                d.assign[last, nv];
            };
            continue;
        };
        if[ch == 91] {
            // [section]
            // the ']' must come before any inline comment
            expr limit_at = before_comment[src, a, b];
            mut close     = a + 1;
            limit[close < limit_at && src[close] != 93][close += 1] {};
            if[close >= limit_at] {
                return d.fail[document::E_UNCLOSED, a];
            };
            expr name  = src[a + 1 until close];
            expr found = d.get[root, name];
            if[found != NONE && d.kind[found] == document::TABLE] {
                set section = found;
            } else {
                expr t = d.add_table[]?;
                d.put_key[root, name, t]?;
                set section = t;
            };
            set last = NONE;
            continue;
        };
        // name = value / name: value
        mut sep = a;
        limit[sep < b && src[sep] != 61 && src[sep] != 58][sep += 1] {};
        if[sep >= b] {
            return d.fail[document::E_CHAR, a];
        };
        expr ke = trim_end[src, a, sep];
        expr va = trim_start[src, sep + 1, b];
        // an inline comment may follow the separator's own whitespace ("a = ;c")
        mut ve = trim_end[src, va, before_comment[src, sep + 1, b]];
        if[ve < va] {
            set ve = va;
        };
        expr koff = d.push_str[src[a until ke]]?;
        expr v    = d.add_string[src[va until ve]]?;
        d.append_keyed[section, koff, ke - a, v];
        set last = v;
    };
    return Ok[root];
}
