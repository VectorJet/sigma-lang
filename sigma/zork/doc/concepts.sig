/*
 * zork/doc/concepts — `sig explain <concept>`: the book's own summary of a
 * language concept.
 *
 *   sig explain provenance
 *   sig explain own --md
 *
 * The registry sigma/zork/registry/concepts.reg is generated from the book
 * (tools/zork/genconcepts.sigs) and embedded here: per concept a name,
 * aliases, the book section, its title, opening prose (text), first table
 * (row), first example (code), subsections (sub) and related concepts (see).
 * zd_concept_find matches a name or alias with case, '-', '_' and ' ' not
 * told apart; zd_concept_render writes the entry as terminal text or as
 * Markdown (zd_set_md).
 */

use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_len,
    from rt
];

const CONCEPTS: str = @embedFile["sigma/zork/registry/concepts.reg"];

const WIDTH: i64 = 80;

mut G_md: i64 = 0; // 1: Markdown output

export func zd_set_md[on: i64] {
    set G_md = on;
}

export func zd_md[] return[i64] {
    return G_md;
}

func reg_base[] return[i64] {
    @unsafe {
        return bitcast[CONCEPTS.data, i64];
    };
}

func reg_len[] return[i64] {
    return CONCEPTS.len as i64;
}

// the end of the line starting at p (the newline, or the registry's end)
func line_end[p: i64] return[i64] {
    expr e     = reg_base[] +% reg_len[];
    mut q: i64 = p;
    limit[q < e && byte_of[q] != 10][q +%= 1] {};
    return q;
}

// does the line [p, e) start with the key word k and a space?
func line_key[p: i64, e: i64, k_text: cstr] return[i64] {
    expr k = cstr_addr[k_text];
    expr n = cstr_len[k_text];
    if[e -% p <= n] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[byte_of[p +% i] != byte_of[k +% i]] {
            return 0;
        };
    };
    return (byte_of[p +% n] == 32) as i64;
}

// a byte folded for matching: lower case, '-' '_' ' ' all '-'
func fold[c: i64] return[i64] {
    if[c >= 65 && c <= 90] {
        return c +% 32;
    };
    if[c == 95 || c == 32] {
        return 45;
    };
    return c;
}

// [p, n) and [q, m) the same name, folded?
export func zd_same_name[p: i64, n: i64, q: i64, m: i64] return[i64] {
    if[n != m] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[fold[byte_of[p +% i]] != fold[byte_of[q +% i]]] {
            return 0;
        };
    };
    return 1;
}

// the registry offset of the `concept` line whose name or an alias is
// [p, n), or -1
export func zd_concept_find[p: i64, n: i64] return[i64] {
    expr rbase   = reg_base[];
    expr e       = rbase +% reg_len[];
    mut at: i64  = rbase;
    mut cur: i64 = 0 -% 1;
    limit[at < e] {
        expr le = line_end[at];
        if[line_key[at, le, "concept"] == 1] {
            set cur = at -% rbase;
            if[zd_same_name[at +% 8, le -% at -% 8, p, n] == 1] {
                return cur;
            };
        } elif[cur >= 0 && line_key[at, le, "alias"] == 1] {
            if[zd_same_name[at +% 6, le -% at -% 6, p, n] == 1] {
                return cur;
            };
        };
        set at = le +% 1;
    };
    return 0 -% 1;
}

// the concept names that contain [p, n) (folded), comma-separated, into b;
// the count
export func zd_concept_near[b: i64, p: i64, n: i64] return[i64] {
    expr rbase  = reg_base[];
    expr e      = rbase +% reg_len[];
    mut at: i64 = rbase;
    mut k: i64  = 0;
    limit[at < e] {
        expr le = line_end[at];
        if[line_key[at, le, "concept"] == 1 || line_key[at, le, "alias"] == 1] {
            mut s: i64 = at;
            limit[byte_of[s] != 32][s +%= 1] {};
            set s +%= 1;
            expr sn      = le -% s;
            mut hit: i64 = 0;
            mut i: i64   = 0;
            limit[i +% n <= sn && hit == 0][i +%= 1] {
                set hit = zd_same_name[s +% i, n, p, n];
            };
            if[hit == 1 && line_key[at, le, "concept"] == 1] {
                if[k > 0] {
                    buf_cstr[b, ", "];
                };
                buf_mem[b, s, sn];
                set k +%= 1;
            } elif[hit == 1] {
                // an alias: name its concept (the last `concept` line above)
                mut c: i64 = at;
                limit[c > rbase && line_key[c, line_end[c], "concept"] == 0] {
                    set c -%= 1;
                    limit[c > rbase && byte_of[c -% 1] != 10][c -%= 1] {};
                };
                expr ce = line_end[c];
                if[k > 0] {
                    buf_cstr[b, ", "];
                };
                buf_mem[b, c +% 8, ce -% c -% 8];
                set k +%= 1;
            };
        };
        set at = le +% 1;
        if[k >= 8] {
            break;
        };
    };
    return k;
}

/*
 * ── text layout ─────────────────────────────────────────────────────────
 */

// [p, n) wrapped at WIDTH with every line indented by ind spaces; in
// Markdown the paragraph is written on one line, as it is
export func zd_wrap[b: i64, p: i64, n: i64, ind: i64] {
    if[G_md == 1] {
        buf_mem[b, p, n];
        buf_byte[b, 10];
        return;
    };
    mut col: i64 = 0;
    mut i: i64   = 0;
    limit[i < n] {
        limit[i < n && byte_of[p +% i] == 32][i +%= 1] {};
        if[i >= n] {
            break;
        };
        mut j: i64 = i;
        limit[j < n && byte_of[p +% j] != 32][j +%= 1] {};
        expr wl = j -% i;
        if[col > 0 && col +% 1 +% wl > WIDTH] {
            buf_byte[b, 10];
            set col = 0;
        };
        if[col == 0] {
            mut s: i64 = 0;
            limit[s < ind][s +%= 1] {
                buf_byte[b, 32];
            };
            set col = ind;
        } else {
            buf_byte[b, 32];
            set col +%= 1;
        };
        zd_inline[b, p +% i, wl];
        set col +%= wl;
        set i = j;
    };
    buf_byte[b, 10];
}

// inline text for the terminal: `code` marks become quotes, \| a bar
export func zd_inline[b: i64, p: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_of[p +% i];
        if[G_md == 0 && c == 96] {
            buf_byte[b, 39];
        } elif[G_md == 0 && c == 92 && i +% 1 < n && byte_of[p +% i +% 1] == 124] {
            // \| in a table cell
        } else {
            buf_byte[b, c];
        };
    };
}

// a table cell's display width (bytes, less the marks zd_inline drops)
func cell_width[p: i64, n: i64] return[i64] {
    mut w: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_of[p +% i];
        if[c == 92 && i +% 1 < n && byte_of[p +% i +% 1] == 124] {
            continue;
        };
        if[(c & 192) != 128] {
            set w +%= 1;
        };
    };
    return w;
}

// the cell k of a row line's text [p, e): its start, its length in *len
func row_cell[p: i64, e: i64, k: i64, len: i64] return[i64] {
    mut i: i64 = 0;
    mut s: i64 = p;
    mut q: i64 = p;
    limit[q <= e][q +%= 1] {
        expr bar = q < e && byte_of[q] == 124 && (q == p || byte_of[q -% 1] != 92);
        if[q == e || bar] {
            if[i == k] {
                mut a: i64 = s;
                mut z: i64 = q;
                limit[a < z && byte_of[a] == 32][a +%= 1] {};
                limit[z > a && byte_of[z -% 1] == 32][z -%= 1] {};
                @unsafe {
                    set deref[bitcast[len, rawptr], i64] = z -% a;
                };
                return a;
            };
            set i +%= 1;
            set s = q +% 1;
        };
    };
    @unsafe {
        set deref[bitcast[len, rawptr], i64] = 0;
    };
    return 0;
}

func rd[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

func row_cells[p: i64, e: i64] return[i64] {
    mut k: i64 = 1;
    mut q: i64 = p;
    limit[q < e][q +%= 1] {
        if[byte_of[q] == 124 && (q == p || byte_of[q -% 1] != 92)] {
            set k +%= 1;
        };
    };
    return k;
}

// the `row` lines from at on, as a table
func render_table[b: i64, at0: i64] {
    expr lenp = buf_new[8];
    expr lp   = buf_data[lenp];
    // the column widths
    mut wid: array[i64, 8];
    mut ncol: i64 = 0;
    mut at: i64   = at0;
    limit[line_key[at, line_end[at], "row"] == 1] {
        expr le = line_end[at];
        expr nc = row_cells[at +% 4, le];
        if[nc > ncol] {
            set ncol = nc;
        };
        mut k: i64 = 0;
        limit[k < nc && k < 8][k +%= 1] {
            expr cp = row_cell[at +% 4, le, k, lp];
            expr w  = cell_width[cp, rd[lp]];
            if[w > wid[k]] {
                set wid[k] = w;
            };
        };
        set at = le +% 1;
    };
    if[ncol > 8] {
        set ncol = 8;
    };
    mut tot: i64 = 4;
    mut k0: i64  = 0;
    limit[k0 < ncol][k0 +%= 1] {
        set tot +%= wid[k0] +% 2;
    };
    if[G_md == 0 && tot > WIDTH] {
        render_stacked[b, at0, ncol, lp];
        return;
    };
    set at         = at0;
    mut first: i64 = 1;
    limit[line_key[at, line_end[at], "row"] == 1] {
        expr le = line_end[at];
        if[G_md == 1] {
            buf_cstr[b, "| "];
            buf_mem[b, at +% 4, le -% at -% 4];
            buf_cstr[b, " |\n"];
            if[first == 1] {
                buf_byte[b, 124];
                mut k: i64 = 0;
                limit[k < ncol][k +%= 1] {
                    buf_cstr[b, "---|"];
                };
                buf_byte[b, 10];
            };
        } else {
            buf_cstr[b, "    "];
            mut k: i64 = 0;
            limit[k < ncol][k +%= 1] {
                expr cp = row_cell[at +% 4, le, k, lp];
                expr cn = rd[lp];
                zd_inline[b, cp, cn];
                if[k +% 1 < ncol] {
                    mut pad: i64 = wid[k] -% cell_width[cp, cn] +% 2;
                    limit[pad > 0][pad -%= 1] {
                        buf_byte[b, 32];
                    };
                };
            };
            buf_byte[b, 10];
            if[first == 1] {
                buf_cstr[b, "    "];
                mut k2: i64  = 0;
                mut tot: i64 = 0;
                limit[k2 < ncol][k2 +%= 1] {
                    set tot +%= wid[k2] +% 2;
                };
                limit[tot > 2][tot -%= 1] {
                    buf_byte[b, 45];
                };
                buf_byte[b, 10];
            };
        };
        set first = 0;
        set at    = le +% 1;
    };
}

// a table too wide for the terminal: each row as its first cell, then
// "Header: cell" lines for the rest
func render_stacked[b: i64, at0: i64, ncol: i64, lp: i64] {
    expr hl     = line_end[at0];
    mut at: i64 = hl +% 1;
    limit[line_key[at, line_end[at], "row"] == 1] {
        expr le = line_end[at];
        expr cp = row_cell[at +% 4, le, 0, lp];
        buf_cstr[b, "    "];
        zd_inline[b, cp, rd[lp]];
        buf_byte[b, 10];
        mut k: i64 = 1;
        limit[k < ncol][k +%= 1] {
            expr t  = buf_new[128];
            expr hp = row_cell[at0 +% 4, hl, k, lp];
            buf_mem[t, hp, rd[lp]];
            buf_cstr[t, ": "];
            expr vp = row_cell[at +% 4, le, k, lp];
            buf_mem[t, vp, rd[lp]];
            zd_wrap[b, buf_data[t], buf_len[t], 6];
        };
        set at = le +% 1;
    };
}

// the entry at registry offset off, rendered into b
export func zd_concept_render[b: i64, off: i64] {
    expr rbase    = reg_base[];
    expr e        = rbase +% reg_len[];
    mut at: i64   = rbase +% off;
    expr nl       = line_end[at];
    expr name     = at +% 8;
    expr name_n   = nl -% at -% 8;
    mut sec: i64  = 0;
    mut secn: i64 = 0;
    mut tit: i64  = 0;
    mut titn: i64 = 0;
    // the header facts first
    mut q: i64 = nl +% 1;
    limit[q < e && line_key[q, line_end[q], "end"] == 0 && byte_of[q] != 101] {
        expr le = line_end[q];
        if[line_key[q, le, "book"] == 1] {
            set sec  = q +% 5;
            set secn = le -% q -% 5;
        } elif[line_key[q, le, "title"] == 1] {
            set tit  = q +% 6;
            set titn = le -% q -% 6;
        };
        set q = le +% 1;
    };
    if[G_md == 1] {
        buf_cstr[b, "## "];
        buf_mem[b, name, name_n];
        buf_cstr[b, "\n\n*"];
        buf_mem[b, tit, titn];
        buf_cstr[b, "* (book "];
        buf_mem[b, sec, secn];
        buf_cstr[b, ")\n"];
    } else {
        buf_cstr[b, "[Zork][Explain] "];
        buf_mem[b, name, name_n];
        buf_cstr[b, ": "];
        zd_inline[b, tit, titn];
        buf_cstr[b, "\n   = book: "];
        buf_mem[b, sec, secn];
        buf_byte[b, 10];
    };
    set at           = nl +% 1;
    mut in_code: i64 = 0;
    mut subs: i64    = 0;
    mut sees: i64    = 0;
    limit[at < e] {
        expr le = line_end[at];
        if[le -% at == 3 && byte_of[at] == 101 && byte_of[at +% 1] == 110 && byte_of[at +% 2] == 100] {
            break;
        };
        if[in_code == 1 && line_key[at, le, "code"] == 0 && !(le -% at == 4 && byte_of[at] == 99)] {
            if[G_md == 1] {
                buf_cstr[b, "```\n"];
            };
            set in_code = 0;
        };
        if[line_key[at, le, "text"] == 1] {
            buf_byte[b, 10];
            zd_wrap[b, at +% 5, le -% at -% 5, 2 -% 2 *% G_md];
        } elif[line_key[at, le, "row"] == 1] {
            buf_byte[b, 10];
            render_table[b, at];
            limit[line_key[at, line_end[at], "row"] == 1] {
                set at = line_end[at] +% 1;
            };
            continue;
        } elif[line_key[at, le, "code"] == 1 || (le -% at == 4 && byte_of[at] == 99 && byte_of[at +% 1] == 111)] {
            // a code line (an empty one is just "code")
            if[in_code == 0] {
                buf_byte[b, 10];
                if[G_md == 1] {
                    buf_cstr[b, "```sigma\n"];
                } else {
                    buf_cstr[b, "  Example:\n"];
                };
                set in_code = 1;
            };
            if[G_md == 0 && le -% at > 5] {
                buf_cstr[b, "    "];
            };
            if[le -% at > 5] {
                buf_mem[b, at +% 5, le -% at -% 5];
            };
            buf_byte[b, 10];
        } elif[line_key[at, le, "sub"] == 1] {
            if[subs == 0] {
                buf_byte[b, 10];
                if[G_md == 1] {
                    buf_cstr[b, "More in the book:\n\n"];
                } else {
                    buf_cstr[b, "  More in the book:\n"];
                };
            };
            if[G_md == 1] {
                buf_cstr[b, "- "];
            } else {
                buf_cstr[b, "    "];
            };
            zd_inline[b, at +% 4, le -% at -% 4];
            buf_byte[b, 10];
            set subs +%= 1;
        } elif[line_key[at, le, "see"] == 1] {
            if[sees == 0] {
                buf_byte[b, 10];
                if[G_md == 1] {
                    buf_cstr[b, "See also: "];
                } else {
                    buf_cstr[b, "  See also: "];
                };
            } else {
                buf_cstr[b, ", "];
            };
            if[G_md == 1] {
                buf_byte[b, 96];
                buf_mem[b, at +% 4, le -% at -% 4];
                buf_byte[b, 96];
            } else {
                buf_mem[b, at +% 4, le -% at -% 4];
            };
            set sees +%= 1;
        };
        set at = le +% 1;
    };
    if[in_code == 1 && G_md == 1] {
        buf_cstr[b, "```\n"];
    };
    if[sees > 0] {
        if[G_md == 0] {
            buf_cstr[b, " (sig explain NAME)"];
        };
        buf_byte[b, 10];
    };
}

// every concept name, one per line with its title, into b
export func zd_concept_list[b: i64] {
    expr rbase  = reg_base[];
    expr e      = rbase +% reg_len[];
    mut at: i64 = rbase;
    limit[at < e] {
        expr le = line_end[at];
        if[line_key[at, le, "concept"] == 1] {
            buf_cstr[b, "  "];
            buf_mem[b, at +% 8, le -% at -% 8];
            mut pad: i64 = 20 -% (le -% at -% 8);
            limit[pad > 0][pad -%= 1] {
                buf_byte[b, 32];
            };
            // its title line
            mut q: i64 = le +% 1;
            limit[q < e && line_key[q, line_end[q], "title"] == 0] {
                set q = line_end[q] +% 1;
            };
            if[q < e] {
                buf_byte[b, 32];
                zd_inline[b, q +% 6, line_end[q] -% q -% 6];
            };
            buf_byte[b, 10];
        };
        set at = le +% 1;
    };
}
