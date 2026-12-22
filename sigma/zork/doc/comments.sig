/*
 * zork/doc/comments — the doc comment written above a declaration or at the
 * top of a module (zx_doc, zx_block_text, zx_module_doc).
 */

use[buf_byte, buf_mem, byte_of, mem_eq, range_is from rt];

/*
 * ── doc comments ────────────────────────────────────────────────────────
 */

// the line [p, e) without leading blanks: its start
func skip_blank[p: i64, e: i64] return[i64] {
    mut q: i64 = p;
    limit[q < e && (byte_of[q] == 32 || byte_of[q] == 9)][q +%= 1] {};
    return q;
}

// the start of line l (1-based) in [t, t + n), or -1
func line_start[t: i64, n: i64, l: i64] return[i64] {
    if[l < 1] {
        return 0 -% 1;
    };
    mut cur: i64 = 1;
    mut i: i64   = 0;
    limit[i < n && cur < l][i +%= 1] {
        if[byte_of[t +% i] == 10] {
            set cur +%= 1;
        };
    };
    if[cur < l] {
        return 0 -% 1;
    };
    return t +% i;
}

func line_stop[p: i64, e: i64] return[i64] {
    mut q: i64 = p;
    limit[q < e && byte_of[q] != 10][q +%= 1] {};
    return q;
}

// is the line at s (blanks skipped) an attribute or a contract clause,
// which sits between a declaration and its comment?
func is_clause_line[s: i64, e: i64] return[i64] {
    expr c = byte_of[s];
    if[c == 64 || c == 35] {
        return 1; // @profile[...], @zork ..., #[...]
    };
    if[range_is[s, 4, "pre["] == 1 || range_is[s, 4, "inv["] == 1 || range_is[s, 5, "post["] == 1] {
        return (e -% s >= 4) as i64;
    };
    return 0;
}

// the comment block directly above line l of the text [t, t + n), its
// markers stripped, into b (lines joined with '\n'); 1 when there is one.
// A /* */ block that opens on line 1 is the module's header, not the
// declaration's.
export func zx_doc[b: i64, t: i64, n: i64, l: i64] return[i64] {
    expr e      = t +% n;
    mut ln: i64 = l -% 1;
    // over the declaration's clause lines
    limit[ln >= 1] {
        expr s  = line_start[t, n, ln];
        expr le = line_stop[s, e];
        expr f  = skip_blank[s, le];
        if[f >= le || is_clause_line[f, le] == 0] {
            break;
        };
        set ln -%= 1;
    };
    if[ln < 1] {
        return 0;
    };
    expr s0  = line_start[t, n, ln];
    expr le0 = line_stop[s0, e];
    expr f0  = skip_blank[s0, le0];
    // a // block: the run of // lines ending at ln
    if[le0 -% f0 >= 2 && byte_of[f0] == 47 && byte_of[f0 +% 1] == 47] {
        mut top: i64 = ln;
        limit[top > 1] {
            expr s  = line_start[t, n, top -% 1];
            expr le = line_stop[s, e];
            expr f  = skip_blank[s, le];
            if[le -% f < 2 || byte_of[f] != 47 || byte_of[f +% 1] != 47] {
                break;
            };
            set top -%= 1;
        };
        mut i: i64 = top;
        limit[i <= ln][i +%= 1] {
            expr s     = line_start[t, n, i];
            expr le    = line_stop[s, e];
            mut f: i64 = skip_blank[s, le] +% 2;
            if[f < le && byte_of[f] == 47] {
                set f +%= 1; // ///
            };
            if[f < le && byte_of[f] == 32] {
                set f +%= 1;
            };
            if[i > top] {
                buf_byte[b, 10];
            };
            buf_mem[b, f, le -% f];
        };
        return 1;
    };
    // a /* */ block that ends at ln
    if[le0 -% f0 >= 2 && byte_of[le0 -% 1] == 47 && byte_of[le0 -% 2] == 42] {
        mut top: i64 = ln;
        limit[top >= 1] {
            expr s  = line_start[t, n, top];
            expr le = line_stop[s, e];
            expr f  = skip_blank[s, le];
            if[le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 42] {
                break;
            };
            set top -%= 1;
        };
        if[top < 1 || top == 1] {
            return 0;
        };
        zx_block_text[b, t, n, top, ln];
        return 1;
    };
    return 0;
}

// lines top..bot of a /* */ comment, the markers and " * " gutters gone
export func zx_block_text[b: i64, t: i64, n: i64, top: i64, bot: i64] {
    expr e         = t +% n;
    mut first: i64 = 1;
    mut i: i64     = top;
    limit[i <= bot][i +%= 1] {
        expr s      = line_start[t, n, i];
        mut le: i64 = line_stop[s, e];
        mut f: i64  = skip_blank[s, le];
        if[i == top && le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 42] {
            set f +%= 2;
            limit[f < le && byte_of[f] == 42][f +%= 1] {};
        };
        if[i == bot && le -% f >= 2 && byte_of[le -% 1] == 47 && byte_of[le -% 2] == 42] {
            set le -%= 2;
        };
        if[f < le && byte_of[f] == 42] {
            set f +%= 1;
        };
        if[f < le && byte_of[f] == 32] {
            set f +%= 1;
        };
        limit[le > f && (byte_of[le -% 1] == 32 || byte_of[le -% 1] == 42) && i == bot][le -%= 1] {};
        if[le <= f && (i == top || i == bot)] {
            continue;
        };
        if[first == 0] {
            buf_byte[b, 10];
        };
        set first = 0;
        buf_mem[b, f, le -% f];
    };
}

// the module's header comment (a /* */ block opening on line 1, or a //
// run from line 1), into b; 1 when there is one
export func zx_module_doc[b: i64, t: i64, n: i64] return[i64] {
    expr e  = t +% n;
    expr le = line_stop[t, e];
    expr f  = skip_blank[t, le];
    if[le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 42] {
        mut bot: i64 = 1;
        mut s: i64   = t;
        limit[s < e] {
            expr l2 = line_stop[s, e];
            if[l2 -% s >= 2 && mem_eq[l2 -% 2, 2, "*/", 2] == 1] {
                break;
            };
            set bot +%= 1;
            set s = l2 +% 1;
        };
        zx_block_text[b, t, n, 1, bot];
        return 1;
    };
    if[le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 47] {
        mut i: i64 = 1;
        mut s: i64 = t;
        limit[s < e] {
            expr l2 = line_stop[s, e];
            expr f2 = skip_blank[s, l2];
            if[l2 -% f2 < 2 || byte_of[f2] != 47 || byte_of[f2 +% 1] != 47] {
                break;
            };
            mut q: i64 = f2 +% 2;
            if[q < l2 && byte_of[q] == 32] {
                set q +%= 1;
            };
            if[i > 1] {
                buf_byte[b, 10];
            };
            buf_mem[b, q, l2 -% q];
            set i +%= 1;
            set s = l2 +% 1;
        };
        return 1;
    };
    return 0;
}
