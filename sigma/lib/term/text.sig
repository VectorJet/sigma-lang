/*
 * term/text — text measured in terminal columns (after string-width,
 * strip-ansi, slice-ansi and wrap-ansi). 7-bit ESC and UTF-8 C1 CSI / OSC / DCS /
 * SOS / PM / APC / ST controls take no columns and are copied through.
 * Wide (East Asian W/F, presented emoji) characters take two; nonspacing
 * marks and controls take none, while spacing marks and Indic conjunct
 * consonants contribute their visible widths. Text is measured by grapheme
 * cluster (what
 * a reader sees as one character: a letter and its accents, an emoji ZWJ
 * sequence, a flag), segmented by Unicode's rules (UAX #29, Unicode 17).
 *
 *   text::width["日本\x1b[1mx\x1b[0m"]          5
 *   text::pad[w, "ok", 6, text::ALIGN_RIGHT]   "    ok"
 *   text::truncate[w, s, 10, "…"]              at most 10 columns
 *   text::wrap[w, s, 80]                       words wrapped at 80 columns
 *
 * Output goes to a writer, so nothing allocates.
 */

mode[functional];

use[std::core::errors];
use[std::io::writer];
use[term::width_table];
use[term::grapheme_table];

const ALIGN_LEFT: i64   = 0;
const ALIGN_RIGHT: i64  = 1;
const ALIGN_CENTER: i64 = 2;

// ---- code points -------------------------------------------------------------------------------------

private func in_zero[cp: i64] return[bool] {
    mut lo: i64 = 0;
    mut hi      = width_table::ZERO_RANGES - 1;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        if[cp < width_table::ZERO[mid * 2]] {
            set hi = mid - 1;
        } elif[cp > width_table::ZERO[mid * 2 + 1]] {
            set lo = mid + 1;
        } else {
            return true;
        };
    };
    return false;
}

private func in_wide[cp: i64] return[bool] {
    mut lo: i64 = 0;
    mut hi      = width_table::WIDE_RANGES - 1;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        if[cp < width_table::WIDE[mid * 2]] {
            set hi = mid - 1;
        } elif[cp > width_table::WIDE[mid * 2 + 1]] {
            set lo = mid + 1;
        } else {
            return true;
        };
    };
    return false;
}

// the columns code point cp takes: 0, 1 or 2
func char_width[cp: i64] return[i64] {
    if[cp < 32 || (cp >= 127 && cp < 160)] {
        return 0;
    };
    if[cp < 0x300] {
        return 1 - (cp == 0xAD) as i64;
    };
    if[in_zero[cp]] {
        // Halfwidth voiced and semi-voiced sound marks are spacing glyphs,
        // despite Grapheme_Extend joining them to the preceding kana.
        if[cp == 0xFF9E || cp == 0xFF9F] {
            return 1;
        };
        return 0;
    };
    if[in_wide[cp]] {
        return 2;
    };
    return 1;
}

// the byte length of the UTF-8 sequence starting with b (1 for a stray byte)
func utf8_len[b: i64] return[i64] {
    if[b < 0xC0] { return 1; };
    if[b < 0xE0] { return 2; };
    if[b < 0xF0] { return 3; };
    return 4;
}

// the code point at s[i] (U+FFFD for a malformed or cut-off sequence)
func code_point_at[s: str, i: i64] return[i64] {
    expr b0 = s[i] as i64;
    expr n  = utf8_len[b0];
    if[n == 1] {
        if[b0 < 128] {
            return b0;
        };
        return 0xFFFD;
    };
    if[i + n > (s.len as i64)] {
        return 0xFFFD;
    };
    mut cp     = b0 & (0x7F >> n);
    mut k: i64 = 1;
    limit[k < n][k += 1] {
        expr b = s[i + k] as i64;
        if[(b & 0xC0) != 0x80] {
            return 0xFFFD;
        };
        set cp = (cp << 6) | (b & 0x3F);
    };
    return cp;
}

// the byte length of the escape sequence at s[i], 0 if there is none: CSI,
// control strings (OSC / DCS / SOS / PM / APC), or the two-byte ESC x form.
func escape_len[s: str, i: i64] return[i64] {
    expr n  = s.len as i64;
    expr cp = code_point_at[s, i];
    // UTF-8 encoded C1 controls: CSI, DCS, SOS, OSC, PM and APC.
    if[cp == 0x9B] {
        mut j = i + utf8_len[s[i] as i64];
        limit[j < n][j += utf8_len[s[j] as i64]] {
            expr c = code_point_at[s, j];
            if[c >= 0x40 && c <= 0x7E] {
                return j + 1 - i;
            };
        };
        return n - i;
    };
    if[cp == 0x90 || cp == 0x98 || cp == 0x9D || cp == 0x9E || cp == 0x9F] {
        mut j = i + utf8_len[s[i] as i64];
        limit[j < n] {
            expr c = code_point_at[s, j];
            if[c == 0x9C || (cp == 0x9D && c == 7)] {
                return j + utf8_len[s[j] as i64] - i;
            };
            if[c == 27 && j + 1 < n && s[j + 1] == 92] {
                return j + 2 - i;
            };
            set j += utf8_len[s[j] as i64];
        };
        return n - i;
    };
    if[cp == 0x9C] {
        return utf8_len[s[i] as i64];
    };
    if[cp != 27] {
        return 0;
    };
    if[i + 1 >= n] {
        return 1;
    };
    expr k = s[i + 1] as i64;
    if[k == 91] {
        mut j = i + 2;
        limit[j < (s.len as i64)][j += 1] {
            expr c = s[j] as i64;
            if[c >= 0x40 && c <= 0x7E] {
                return j + 1 - i;
            };
        };
        return (s.len as i64) - i;
    };
    // OSC, DCS, SOS, PM and APC are control strings. Only OSC also accepts BEL;
    // all of them end at ST (ESC backslash), so their payload takes no columns.
    if[k == 93 || k == 80 || k == 88 || k == 94 || k == 95] {
        mut j = i + 2;
        limit[j < (s.len as i64)][j += 1] {
            if[k == 93 && s[j] == 7] {
                return j + 1 - i;
            };
            if[s[j] == 27 && j + 1 < (s.len as i64) && s[j + 1] == 92] {
                return j + 2 - i;
            };
        };
        return (s.len as i64) - i;
    };
    return 2;
}

// ---- grapheme clusters -----------------------------------------------------------------------------

// Grapheme_Cluster_Break values (grapheme_table)
const GCB_CR: i64      = 1;
const GCB_LF: i64      = 2;
const GCB_CONTROL: i64 = 3;
const GCB_EXTEND: i64  = 4;
const GCB_ZWJ: i64     = 5;
const GCB_RI: i64      = 6;
const GCB_PREPEND: i64 = 7;
const GCB_SPACING: i64 = 8;
const GCB_L: i64       = 9;
const GCB_V: i64       = 10;
const GCB_T: i64       = 11;
const GCB_LV: i64      = 12;
const GCB_LVT: i64     = 13;

// the code point's packed break properties (grapheme_table's value)
func break_props[cp: i64] return[i64] {
    expr t      = grapheme_table::TABLE;
    mut lo: i64 = 0;
    mut hi      = grapheme_table::RANGES - 1;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        expr at  = mid * 8;
        expr a   = ((t[at] as i64) << 16) | ((t[at + 1] as i64) << 8) | (t[at + 2] as i64);
        expr b   = ((t[at + 3] as i64) << 16) | ((t[at + 4] as i64) << 8) | (t[at + 5] as i64);
        if[cp < a] {
            set hi = mid - 1;
        } elif[cp > b] {
            set lo = mid + 1;
        } else {
            return ((t[at + 6] as i64) << 8) | (t[at + 7] as i64);
        };
    };
    return 0;
}

// The byte where the grapheme cluster starting at byte i of s ends (UAX #29:
// GB3-GB13 with GB9c for Indic conjuncts and GB11 for emoji ZWJ sequences).
func cluster_end[s: str, i: i64] return[i64] {
    expr n = s.len as i64;
    if[i >= n] {
        return n;
    };
    mut j          = i + utf8_len[s[i] as i64];
    mut prev       = break_props[code_point_at[s, i]];
    mut ri: i64    = 0; // regional indicators so far in a row
    mut emoji: i64 = 0; // 1: Extended_Pictographic Extend*, 2: then ZWJ
    mut conj: i64  = 0; // 1: InCB Consonant (Extend|Linker)*, 2: with a Linker
    track[prev, ri, emoji, conj];
    set ri    = G_ri;
    set emoji = G_emoji;
    set conj  = G_conj;
    limit[j < n] {
        expr cur = break_props[code_point_at[s, j]];
        if[!joins[prev, cur, ri, emoji, conj]] {
            return j;
        };
        track[cur, ri, emoji, conj];
        set ri    = G_ri;
        set emoji = G_emoji;
        set conj  = G_conj;
        set prev  = cur;
        set j += utf8_len[s[j] as i64];
    };
    return n;
}

// the states after a code point (cluster_end's)
mut G_ri: i64    = 0;
mut G_emoji: i64 = 0;
mut G_conj: i64  = 0;

private func track[p: i64, ri: i64, emoji: i64, conj: i64] {
    @unsafe {
        expr gcb  = p & 15;
        expr incb = (p >> 5) & 3;
        if[gcb == GCB_RI] {
            set G_ri = ri + 1;
        } else {
            set G_ri = 0;
        };
        if[(p & 16) != 0] {
            set G_emoji = 1;
        } elif[gcb == GCB_EXTEND && emoji == 1] {
            set G_emoji = 1;
        } elif[gcb == GCB_ZWJ && emoji == 1] {
            set G_emoji = 2;
        } else {
            set G_emoji = 0;
        };
        if[incb == 1] {
            set G_conj = 1;
        } elif[incb == 3 && conj >= 1] {
            set G_conj = 2;
        } elif[incb == 2 && conj >= 1] {
            set G_conj = conj;
        } else {
            set G_conj = 0;
        };
    };
}

// whether there is no cluster boundary between prev and cur
private func joins[prev: i64, cur: i64, ri: i64, emoji: i64, conj: i64] return[bool] {
    expr a = prev & 15;
    expr b = cur & 15;
    if[a == GCB_CR && b == GCB_LF] {
        return true;
    };
    if[a == GCB_CR || a == GCB_LF || a == GCB_CONTROL || b == GCB_CR || b == GCB_LF || b == GCB_CONTROL] {
        return false;
    };
    if[a == GCB_L && (b == GCB_L || b == GCB_V || b == GCB_LV || b == GCB_LVT)] {
        return true;
    };
    if[(a == GCB_LV || a == GCB_V) && (b == GCB_V || b == GCB_T)] {
        return true;
    };
    if[(a == GCB_LVT || a == GCB_T) && b == GCB_T] {
        return true;
    };
    if[b == GCB_EXTEND || b == GCB_ZWJ || b == GCB_SPACING || a == GCB_PREPEND] {
        return true;
    };
    if[((cur >> 5) & 3) == 1 && conj == 2] {
        return true;
    };
    if[a == GCB_ZWJ && (cur & 16) != 0 && emoji == 2] {
        return true;
    };
    if[a == GCB_RI && b == GCB_RI && (ri % 2) == 1] {
        return true;
    };
    return false;
}

// Cluster width follows terminal presentation rather than merely taking the
// widest scalar: sum visible marks/consonants, but collapse emoji and Hangul
// syllables according to their presentation rules.
private func is_hangul[cp: i64] return[bool] {
    return (cp >= 0x1100 && cp <= 0x11FF)
        || (cp >= 0xA960 && cp <= 0xA97C)
        || (cp >= 0xAC00 && cp <= 0xD7A3)
        || (cp >= 0xD7B0 && cp <= 0xD7C6)
        || (cp >= 0xD7CB && cp <= 0xD7FB);
}

private func hangul_width[cp: i64] return[i64] {
    // Vowels and trailing Jamo are one cell even though the generated
    // per-code-point zero-width table marks them as composition parts.
    if[(cp >= 0x1160 && cp <= 0x11FF)
        || (cp >= 0xD7B0 && cp <= 0xD7C6)
        || (cp >= 0xD7CB && cp <= 0xD7FB)] {
        return 1;
    };
    return char_width[cp];
}

private func is_prepend_mark[cp: i64] return[bool] {
    return (cp >= 0x600 && cp <= 0x605)
        || cp == 0x6DD || cp == 0x890 || cp == 0x891 || cp == 0x8E2
        || cp == 0x110BD || cp == 0x110CD;
}

private func is_emoji_modifier[cp: i64] return[bool] {
    return cp >= 0x1F3FB && cp <= 0x1F3FF;
}

/*
 * A terminal column count for one extended grapheme cluster. Ordinary
 * clusters sum visible scalar widths (notably Indic conjuncts and spacing
 * marks); emoji, Hangul syllables and prepended signs have terminal-specific
 * cluster rules matching string-width.
 */
func cluster_width[s: str, i: i64, end: i64] return[i64] {
    mut first: i64          = 0 - 1;
    mut base: i64           = 0 - 1;
    mut prev: i64           = 0 - 1;
    mut sum: i64            = 0;
    mut prepends: i64       = 0;
    mut modifiers: i64      = 0;
    mut ri: i64             = 0;
    mut emoji: bool         = false;
    mut modifier_pair: bool = false;
    mut text_style: bool    = false;
    mut after_zwj: bool     = false;
    mut past_zwj: bool      = false;
    mut zwj_emoji: bool     = false;
    mut k                   = i;
    limit[k < end] {
        expr cp    = code_point_at[s, k];
        expr props = break_props[cp];
        if[first < 0] {
            set first = cp;
        };
        if[is_prepend_mark[cp] && base < 0] {
            set prepends += 1;
        } elif[cp == 0xFE0F] {
            if[base >= 0 && ((break_props[base] & 16) != 0 || base == 35 || base == 42 || (base >= 48 && base <= 57))] {
                set emoji = true;
            };
        } elif[cp == 0xFE0E] {
            if[base >= 0 && (break_props[base] & 128) != 0 && base <= 0xFFFF] {
                set text_style = true;
            };
        } elif[cp == 0x200D] {
            set after_zwj = true;
            set past_zwj  = true;
        } elif[(props & 15) == GCB_RI] {
            set ri += 1;
            set sum += char_width[cp];
        } elif[is_emoji_modifier[cp]] {
            if[prev >= 0 && (break_props[prev] & 256) != 0] {
                set modifier_pair = true;
            } elif[prev < 0 || prev != 0x200D] {
                set modifiers += 1;
            };
        } else {
            if[after_zwj && (props & 16) != 0] {
                set zwj_emoji = true;
            };
            set after_zwj = false;
            if[base < 0 && (char_width[cp] > 0 || is_hangul[cp])] {
                set base = cp;
            };
            if[base == cp && (props & 128) != 0] {
                set emoji = true;
            };
            // A ZWJ ends ordinary scalar-width accumulation. A following EP
            // still upgrades the cluster to emoji width via `zwj_emoji`.
            if[!past_zwj] {
                set sum += char_width[cp];
            };
        };
        set prev = cp;
        set k += utf8_len[s[k] as i64];
    };
    if[first < 0] {
        return 0;
    };
    if[base >= 0 && is_hangul[base]] {
        return hangul_width[base] + modifiers * 2;
    };
    if[ri > 0 || emoji || zwj_emoji || modifier_pair] {
        if[text_style] {
            // A text-presentation emoji no longer fills the prepended mark's
            // cell, so that mark keeps its own column.
            return prepends + 1 + modifiers * 2;
        };
        return 2 + modifiers * 2;
    };
    // A VS16 sequence is double-width, while an unqualified keycap is text.
    if[prepends > 0] {
        if[sum >= 2] {
            return sum + modifiers * 2;
        };
        return prepends + sum + modifiers * 2;
    };
    return sum + modifiers * 2;
}

// ---- measuring ---------------------------------------------------------------------------------------

// the columns s takes on a terminal
func width[s: str] return[i64] {
    mut cols: i64 = 0;
    mut i: i64    = 0;
    limit[i < (s.len as i64)] {
        expr e = escape_len[s, i];
        if[e > 0] {
            set i += e;
        } else {
            expr e2 = cluster_end[s, i];
            set cols += cluster_width[s, i, e2];
            set i = e2;
        };
    };
    return cols;
}

// s without its escape sequences
func strip[w: writer::writer, s: str] return[i64!errors::CoreError] {
    @unsafe {
        mut n: i64     = 0;
        mut start: i64 = 0;
        mut i: i64     = 0;
        limit[i < (s.len as i64)] {
            expr e = escape_len[s, i];
            if[e > 0] {
                set n += w.write_str[s[start until i]]?;
                set i += e;
                set start = i;
            } else {
                set i += 1;
            };
        };
        set n += w.write_str[s[start until (s.len as i64)]]?;
        return Ok[n];
    };
}

// ---- layout ------------------------------------------------------------------------------------------

func spaces[w: writer::writer, k: i64] return[i64!errors::CoreError] {
    @unsafe {
        mut n: i64 = 0;
        mut left   = k;
        limit[left > 0] {
            mut chunk = left;
            if[chunk > 16] {
                set chunk = 16;
            };
            set n += w.write_str["                "[0 until chunk]]?;
            set left -= chunk;
        };
        return Ok[n];
    };
}

// s padded with spaces to cols columns (unchanged when already wider)
func pad[w: writer::writer, s: str, cols: i64, align: i64] return[i64!errors::CoreError] {
    @unsafe {
        mut gap = cols - width[s];
        if[gap < 0] {
            set gap = 0;
        };
        mut before: i64 = 0;
        if[align == ALIGN_RIGHT] {
            set before = gap;
        } elif[align == ALIGN_CENTER] {
            set before = gap / 2;
        };
        mut n = spaces[w, before]?;
        set n += w.write_str[s]?;
        set n += spaces[w, gap - before]?;
        return Ok[n];
    };
}

// s cut to at most cols columns, ending in tail (e.g. "…") when it was cut.
// Escape sequences after the cut are still written, so a closing reset is
// not lost.
func truncate[w: writer::writer, s: str, cols: i64, tail: str] return[i64!errors::CoreError] {
    @unsafe {
        if[width[s] <= cols] {
            expr all = w.write_str[s]?;
            return Ok[all];
        };
        expr room     = cols - width[tail];
        mut n: i64    = 0;
        mut used: i64 = 0;
        mut cut       = false;
        mut i: i64    = 0;
        limit[i < (s.len as i64)] {
            expr e = escape_len[s, i];
            if[e > 0] {
                set n += w.write_str[s[i until (i + e)]]?;
                set i += e;
            } else {
                expr k  = cluster_end[s, i] - i;
                expr cw = cluster_width[s, i, i + k];
                if[!cut && used + cw > room] {
                    set n += w.write_str[tail]?;
                    set cut = true;
                };
                if[!cut] {
                    set n += w.write_str[s[i until (i + k)]]?;
                    set used += cw;
                };
                set i += k;
            };
        };
        return Ok[n];
    };
}

// s with its words wrapped to lines of at most cols columns: breaks at
// spaces, a word longer than a line is broken where it reaches the edge,
// and newlines in s start a new line. Runs of spaces collapse to one.
func wrap[w: writer::writer, s: str, cols: i64] return[i64!errors::CoreError] {
    @unsafe {
        mut n: i64   = 0;
        mut col: i64 = 0;
        mut i: i64   = 0;
        limit[i < (s.len as i64)] {
            if[s[i] == 32] {
                set i += 1;
                continue;
            };
            if[s[i] == 10] {
                set n += w.write_str["\n"]?;
                set col = 0;
                set i += 1;
                continue;
            };
            // the word s[i until j]
            mut j = i;
            limit[j < (s.len as i64) && s[j] != 32 && s[j] != 10] {
                expr e = escape_len[s, j];
                if[e > 0] {
                    set j += e;
                } else {
                    set j += utf8_len[s[j] as i64];
                };
            };
            if[j > (s.len as i64)] {
                set j = (s.len as i64);
            };
            expr word = s[i until j];
            expr ww   = width[word];
            if[col > 0 && col + 1 + ww > cols] {
                set n += w.write_str["\n"]?;
                set col = 0;
            } elif[col > 0] {
                set n += w.write_str[" "]?;
                set col += 1;
            };
            if[ww <= cols - col] {
                set n += w.write_str[word]?;
                set col += ww;
            } else {
                // longer than a line: break it at the edge
                mut k = i;
                limit[k < j] {
                    expr e = escape_len[s, k];
                    if[e > 0] {
                        set n += w.write_str[s[k until (k + e)]]?;
                        set k += e;
                    } else {
                        expr len = cluster_end[s, k] - k;
                        expr cw  = cluster_width[s, k, k + len];
                        if[col + cw > cols && col > 0] {
                            set n += w.write_str["\n"]?;
                            set col = 0;
                        };
                        set n += w.write_str[s[k until (k + len)]]?;
                        set col += cw;
                        set k += len;
                    };
                };
            };
            set i = j;
        };
        return Ok[n];
    };
}

/*
 * ---- line breaking over a byte range -------------------------------------------------------------------
 *
 * For views that draw lines themselves (code, tables, markdown): where the
 * visual line that starts at byte `start` of s ends, without allocating.
 */

const WRAP_NONE: i64 = 0; // one visual line per source line (the view clips it)
const WRAP_CHAR: i64 = 1; // break at the column limit, between grapheme clusters
const WRAP_WORD: i64 = 2; // break after the last space that fits, else as WRAP_CHAR

// the columns of s[a until b]
func range_width[s: str, a: i64, b: i64] return[i64] {
    if[b <= a] { return 0; };
    return width[s[(a as u64) until (b as u64)]];
}

/*
 * The end (exclusive) of the visual line that starts at `start`, at most
 * `cols` columns, for a source line ending at `stop` (its newline excluded).
 * A line always takes at least one cluster, so a cluster wider than `cols`
 * still advances. In WRAP_WORD the end may land on a space: next_line_start
 * skips it.
 */
func break_line[s: str, start: i64, stop: i64, cols: i64, wrap_mode: i64] return[i64] {
    if[wrap_mode == WRAP_NONE || cols <= 0] { return stop; };
    mut p: i64     = start;
    mut used: i64  = 0;
    mut space: i64 = 0 - 1;
    limit[p < stop] {
        expr esc = escape_len[s, p];
        if[esc > 0] { set p += esc; continue; };
        expr e  = cluster_end[s, p];
        expr cw = cluster_width[s, p, e];
        if[used + cw > cols && p > start] {
            // the overflowing cluster is a space: break right there
            if[s[p] == 32] { return p; };
            if[wrap_mode == WRAP_WORD && space > start] { return space; };
            return p;
        };
        if[s[p] == 32] { set space = p; };
        set used += cw;
        set p = e;
    };
    return stop;
}

// where the next visual line starts after a break at `end` (spaces a word wrap broke at are skipped)
func next_line_start[s: str, end: i64, stop: i64, wrap_mode: i64] return[i64] {
    mut p = end;
    if[wrap_mode == WRAP_WORD] {
        limit[p < stop && s[p] == 32] { set p += 1; };
    };
    return p;
}

// how many visual lines s[start until stop] takes at `cols` columns (at least one)
func line_count[s: str, start: i64, stop: i64, cols: i64, wrap_mode: i64] return[i64] {
    mut n: i64 = 1;
    mut p      = start;
    limit[p < stop] {
        expr e = break_line[s, p, stop, cols, wrap_mode];
        expr q = next_line_start[s, e, stop, wrap_mode];
        if[q >= stop] { break; };
        set n += 1;
        set p = max_i[q, p + 1];
    };
    return n;
}

// the end of the source line starting at `start` (the index of its \n, or s.len)
func line_end[s: str, start: i64] return[i64] {
    mut p = start;
    limit[p < (s.len as i64) && s[p] != 10] { set p += 1; };
    return p;
}

private func max_i[a: i64, b: i64] return[i64] {
    if[a > b] { return a; };
    return b;
}
