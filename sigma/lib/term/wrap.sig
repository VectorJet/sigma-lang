/*
 * term/wrap — where the lines of a text element break, and how wide its
 * widest line and word are. term::layout measures and paints text with it.
 */

mode[functional];

use[max from std::core::order];
use[term::text];

// The end of the line that starts at byte `at` of s when lines are `width`
// columns (width < 0: no wrapping; lines end only at newlines). Packed as
// end | next << 32: the line is s[at until end], the next starts at next.
func line_end[s: str, at: i64, width: i64] return[i64] {
    expr n       = s.len as i64;
    mut i        = at;
    mut col: i64 = 0;
    mut brk: i64 = 0 - 1; // the last space that could end the line
    limit[i < n] {
        expr c = s[i] as i64;
        if[c == 10] {
            return i | ((i + 1) << 32);
        };
        expr len = text::cluster_end[s, i] - i;
        expr cw  = text::cluster_width[s, i, i + len];
        if[width >= 0 && col + cw > width && c != 32] {
            if[brk > at] {
                // break at the last space; the next line starts after the spaces
                mut nx = brk;
                limit[nx < n && s[nx] == 32][nx += 1] {
                };
                return brk | (nx << 32);
            };
            if[i == at] {
                // a character wider than the line: take it anyway
                return (i + len) | ((i + len) << 32);
            };
            return i | (i << 32);
        };
        if[c == 32 && i > at] {
            set brk = i;
        };
        set col += cw;
        set i += len;
    };
    return n | (n << 32);
}

// lines of s at width (width < 0: unwrapped)
func line_count[s: str, width: i64] return[i64] {
    expr n = s.len as i64;
    if[n == 0] {
        return 1;
    };
    mut lines: i64 = 0;
    mut at: i64    = 0;
    limit[at < n] {
        set lines += 1;
        expr e = line_end[s, at, width];
        set at = e >> 32;
        if[at >= n && n > 0 && s[n - 1] == 10 && (e & 4294967295) == n - 1] {
            set lines += 1;
        };
    };
    return lines;
}

// the widest line of s, unwrapped
func widest_line[s: str] return[i64] {
    expr n      = s.len as i64;
    mut best    = 0;
    mut at: i64 = 0;
    limit[at < n] {
        expr e   = line_end[s, at, 0 - 1];
        set best = max[best, text::width[s[(at as u64) until ((e & 4294967295) as u64)]]];
        set at   = e >> 32;
    };
    return best;
}

// the widest word of s
func widest_word[s: str] return[i64] {
    expr n     = s.len as i64;
    mut best   = 0;
    mut col    = 0;
    mut i: i64 = 0;
    limit[i < n] {
        expr c = s[i] as i64;
        if[c == 32 || c == 10] {
            set col = 0;
            set i += 1;
            continue;
        };
        expr e = text::cluster_end[s, i];
        set col += text::cluster_width[s, i, e];
        set best = max[best, col];
        set i    = e;
    };
    return best;
}
