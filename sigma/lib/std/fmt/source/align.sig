/*
 * std/fmt/source/align — the source formatter's alignment pass.
 *
 *   align[b] -> b with every marker byte the printer left turned into spaces
 *
 * A marker stands where a column may start: 3 before a field's type, 1
 * before a statement's `=`, 2 before a trailing // comment. Consecutive lines
 * with the same marker and the same indent form a group, and each marker in
 * the group becomes enough spaces (at least one) to start the column where
 * the group's widest line needs it. A blank line, a line without the marker
 * or a change of indent ends the group, so one long name does not push a
 * whole file's columns to the right:
 *
 *   expr x = 1;              expr x          = 1;
 *   expr longerName = 2;  ->  expr longerName = 2;
 *
 * Markers are handled 3, then 1, then 2, since each column is measured with
 * the ones left of it already in place.
 */

use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];

func push_byte[v: vector[u8], c: i64] return[vector[u8]] {
    mut o = v;
    match o.push[(c) as u8] {
        Ok[x] => {},
        Err[e] => { panic["fmt: out of memory"]; },
    };
    return o;
}

// v followed by d[a, b)
func push_mem[v: vector[u8], d: vector[u8], a: i64, b: i64] return[vector[u8]] {
    mut o = v;
    over[k = a until b] {
        match o.push[d.get[k]] {
            Ok[x] => {},
            Err[e] => { panic["fmt: out of memory"]; },
        };
    };
    return o;
}

// the display width of n bytes from p (a marker counts as its one space)
func al_width[d: vector[u8], p: i64, n: i64] return[i64] {
    mut w: i64 = 0;
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        if[((d.get[p +% k] as i64) & 192) != 128] {
            set w += 1;
        };
    };
    return w;
}

func al_indent[d: vector[u8], p: i64, n: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < n && d.get[p +% k] == 32 as u8][k +%= 1] {};
    return k;
}

// offset of marker m in the line p..p+n, or -1
func al_find[d: vector[u8], p: i64, n: i64, m: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        if[(d.get[p +% k] as i64) == m] {
            return k;
        };
    };
    return 0 -% 1;
}

// line j+1 has a trailing comment at the same indent
func bridges[d: vector[u8], starts: vector[i64], j: i64, nl: i64, n: i64, ind: i64] return[i64] {
    if[j +% 1 >= nl] {
        return 0;
    };
    expr s     = starts.get[j +% 1];
    mut e: i64 = n;
    if[j +% 2 < nl] {
        set e = starts.get[j +% 2] -% 1;
    };
    if[al_indent[d, s, e -% s] != ind || al_find[d, s, e -% s, 2] < 0] {
        return 0;
    };
    return 1;
}

// one pass for marker m over b: the new bytes
func al_pass[b: vector[u8], m: i64] return[vector[u8]] {
    expr n  = b.count[];
    mut out = vector_new[u8][heap::default_allocator[]];
    // line starts: line 1 at 0, then one past each line feed
    mut starts = vector_new[i64][heap::default_allocator[]];
    match starts.push[0] {
        Ok[x] => {},
        Err[e] => { panic["fmt: out of memory"]; },
    };
    mut q: i64 = 0;
    limit[q < n][q +%= 1] {
        if[b.get[q] == 10 as u8] {
            match starts.push[q +% 1] {
                Ok[x] => {},
                Err[e] => { panic["fmt: out of memory"]; },
            };
        };
    };
    expr nl    = starts.count[];
    mut i: i64 = 0;
    limit[i < nl] {
        expr ls     = starts.get[i];
        mut le: i64 = n;
        if[i +% 1 < nl] {
            set le = starts.get[i +% 1] -% 1;
        };
        expr off = al_find[b, ls, le -% ls, m];
        if[off < 0] {
            set out = push_mem[out, b, ls, le];
            if[i +% 1 < nl] {
                set out = push_byte[out, 10];
            };
            set i +%= 1;
            continue;
        };
        // the group: lines i..j-1
        expr ind     = al_indent[b, ls, le -% ls];
        mut j: i64   = i;
        mut col: i64 = 0;
        limit[j < nl][j +%= 1] {
            expr s2     = starts.get[j];
            mut e2: i64 = n;
            if[j +% 1 < nl] {
                set e2 = starts.get[j +% 1] -% 1;
            };
            expr o2 = al_find[b, s2, e2 -% s2, m];
            if[al_indent[b, s2, e2 -% s2] != ind || e2 == s2] {
                break;
            };
            if[o2 < 0] {
                // comments stay aligned across one line without one (a field
                // with nothing to say) when the next line has one again
                if[m != 2 || j == i || bridges[b, starts, j, nl, n, ind] == 0] {
                    break;
                };
                continue;
            };
            expr w = al_width[b, s2, o2];
            if[w > col] {
                set col = w;
            };
        };
        limit[i < j][i +%= 1] {
            expr s3     = starts.get[i];
            mut e3: i64 = n;
            if[i +% 1 < nl] {
                set e3 = starts.get[i +% 1] -% 1;
            };
            expr o3 = al_find[b, s3, e3 -% s3, m];
            if[o3 < 0] {
                set out = push_mem[out, b, s3, e3];
                if[i +% 1 < nl] {
                    set out = push_byte[out, 10];
                };
                continue;
            };
            set out      = push_mem[out, b, s3, s3 +% o3];
            mut pad: i64 = col -% al_width[b, s3, o3] +% 1;
            limit[pad > 0][pad -%= 1] {
                set out = push_byte[out, 32];
            };
            set out = push_mem[out, b, s3 +% o3 +% 1, e3];
            if[i +% 1 < nl] {
                set out = push_byte[out, 10];
            };
        };
    };
    return out;
}

export func align[b: vector[u8]] return[vector[u8]] {
    mut r: vector[u8] = al_pass[b, 3];
    set r             = al_pass[r, 1];
    set r             = al_pass[r, 2];
    return r;
}
