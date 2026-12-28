/*
 * std/text/diff — Myers' O((N+M)D) difference algorithm in linear space
 * (the middle-snake divide and conquer of "An O(ND) Difference Algorithm and
 * Its Variations", 1986), over lines, plus unified-diff output.
 *
 *   mut d = diff::lines[old, new]?;             // an edit script
 *   over[i = 0 until d.count[]] {
 *       expr e = d.get[i];                      // diff::Edit: kind, a, b, n
 *   };
 *   expr patch = d.unified[old, new, "a/x", "b/x", 3]?;   // own str
 *   text::free[patch]; d.deinit[];
 *
 * An edit is a run: Equal (n lines a[a..] == b[b..]), Delete (n lines of a
 * from a, at b's position b) or Insert (n lines of b from b, at a). Runs come
 * in order, adjacent runs of one kind are merged, and within a changed
 * region deletions come before insertions, as diff(1) prints them.
 * Lines keep their '\n'; a last line without one is still a line.
 */
mode[functional];

use[std::alloc::heap];
use[std::core::errors];
use[std::core::strings];
use[std::collections::vector];
use[std::collections::text];

const EQUAL: i64  = 0;
const DELETE: i64 = 1;
const INSERT: i64 = 2;

store Edit {
    kind: i64; // EQUAL, DELETE or INSERT
    a:    i64; // first line in a (0-based)
    b:    i64; // first line in b
    n:    i64; // lines in the run
}

// the lines of one text: [start, end) byte pairs and their hashes
store lines_of {
    mut span: vector::vector[i64];
    mut hash: vector::vector[u64];

    op count[self: lines_of] return[i64] {
        return self.hash.count[];
    }

    op line[self: lines_of, s: str, i: i64] return[str] {
        return s[self.span.get[2 * i] until self.span.get[2 * i + 1]] as str;
    }

    op deinit[self: lines_of] {
        self.span.deinit[];
        self.hash.deinit[];
    }
}

private func split[s: str] return[lines_of!errors::CoreError] {
    mut l = lines_of[
        span = vector::vector_new[i64][heap::default_allocator[]],
        hash = vector::vector_new[u64][heap::default_allocator[]],
    ];
    expr n = strings::len[s];
    mut at = 0;
    limit[at < n] {
        mut e = at;
        limit[e < n && s[e] != 10] {
            set e += 1;
        };
        if[e < n] {
            set e += 1;
        };
        l.span.push[at]?;
        l.span.push[e]?;
        l.hash.push[strings::hash[s[at until e] as str]]?;
        set at = e;
    };
    return Ok[l];
}

// the edit script of two texts
store script {
    mut edits: vector::vector[Edit];
    mut la:    lines_of;
    mut lb:    lines_of;
    mut vf:    vector::vector[i64];
    mut vb:    vector::vector[i64];

    op count[self: script] return[i64] {
        return self.edits.count[];
    }

    op get[self: script, i: i64] return[Edit] {
        return self.edits.get[i];
    }

    // lines deleted plus lines inserted
    op distance[self: script] return[i64] {
        mut d = 0;
        over[i = 0 until self.edits.count[]] {
            expr e = self.edits.get[i];
            if[e.kind != EQUAL] {
                set d += e.n;
            };
        };
        return d;
    }

    op is_identical[self: script] return[bool] {
        return self.distance[] == 0;
    }

    op deinit[self: script] {
        self.edits.deinit[];
        self.la.deinit[];
        self.lb.deinit[];
        self.vf.deinit[];
        self.vb.deinit[];
    }

    // a unified diff (diff -u) with ctx lines of context; "" when identical
    op unified[self: script, a: str, b: str, name_a: str, name_b: str, ctx: i64] return[own str!heap::AllocError] {
        mut out    = text::builder_new[heap::default_allocator[]];
        expr ne    = self.edits.count[];
        mut i      = 0;
        mut header = false;
        limit[i < ne] {
            // the next changed run
            limit[i < ne && self.edits.get[i].kind == EQUAL] {
                set i += 1;
            };
            if[i >= ne] {
                break;
            };
            // a hunk: from i back ctx lines, forward while gaps are <= 2*ctx
            mut first = i;
            mut last  = i;
            mut j     = i + 1;
            limit[j < ne] {
                expr e = self.edits.get[j];
                if[e.kind == EQUAL] {
                    if[e.n > 2 * ctx || j == ne - 1] {
                        break;
                    };
                } else {
                    set last = j;
                };
                set j += 1;
            };
            expr fe = self.edits.get[first];
            mut a0  = fe.a - ctx;
            mut b0  = fe.b - ctx;
            if[a0 < 0] { set a0 = 0; };
            if[b0 < 0] { set b0 = 0; };
            expr le = self.edits.get[last];
            mut a1  = le.a + ctx;
            mut b1  = le.b + ctx;
            if[le.kind == DELETE] { set a1 += le.n; };
            if[le.kind == INSERT] { set b1 += le.n; };
            if[a1 > self.la.count[]] { set a1 = self.la.count[]; };
            if[b1 > self.lb.count[]] { set b1 = self.lb.count[]; };
            if[!header] {
                set header = true;
                out.append["--- "]?; out.append[name_a]?; out.append["\n"]?;
                out.append["+++ "]?; out.append[name_b]?; out.append["\n"]?;
            };
            out.append["@@ -"]?;
            range_text[out, a0, a1 - a0]?;
            out.append[" +"]?;
            range_text[out, b0, b1 - b0]?;
            out.append[" @@\n"]?;
            // leading context
            over[k = a0 until fe.a] {
                emit_line[out, " ", self.la.line[a, k]]?;
            };
            over[r = first until last + 1] {
                expr e = self.edits.get[r];
                over[k = 0 until e.n] {
                    if[e.kind == EQUAL] {
                        emit_line[out, " ", self.la.line[a, e.a + k]]?;
                    };
                    if[e.kind == DELETE] {
                        emit_line[out, "-", self.la.line[a, e.a + k]]?;
                    };
                    if[e.kind == INSERT] {
                        emit_line[out, "+", self.lb.line[b, e.b + k]]?;
                    };
                };
            };
            // trailing context
            mut ta = le.a;
            if[le.kind == DELETE] { set ta += le.n; };
            over[k = ta until a1] {
                emit_line[out, " ", self.la.line[a, k]]?;
            };
            set i = last + 1;
        };
        expr r = out.to_owned[];
        out.release[];
        return r;
    }
}

private func range_text[out: inout text::builder, start: i64, n: i64] return[i64!heap::AllocError] {
    mut buf: array[u8, 24];
    mut s = start + 1;
    if[n == 0] {
        set s = start;
    };
    expr k = strings::write_i64[buf[..], s];
    out.append[buf[0 until k] as str]?;
    if[n != 1] {
        out.append[","]?;
        expr m = strings::write_i64[buf[..], n];
        out.append[buf[0 until m] as str]?;
    };
    return Ok[0];
}

private func emit_line[out: inout text::builder, tag: str, line: str] return[i64!heap::AllocError] {
    out.append[tag]?;
    out.append[line]?;
    expr n = strings::len[line];
    if[n == 0 || line[n - 1] != 10] {
        out.append["\n\\ No newline at end of file\n"]?;
    };
    return Ok[0];
}

private func same[d: script, sa: str, sb: str, i: i64, j: i64] return[bool] {
    if[d.la.hash.get[i] != d.lb.hash.get[j]] {
        return false;
    };
    return strings::equal[d.la.line[sa, i], d.lb.line[sb, j]];
}

private func add[d: script, kind: i64, a: i64, b: i64, n: i64] return[i64!errors::CoreError] {
    if[n <= 0] {
        return Ok[0];
    };
    expr c = d.edits.count[];
    if[c > 0] {
        expr p = d.edits.get[c - 1];
        if[p.kind == kind] {
            d.edits.put[c - 1, Edit[kind = kind, a = p.a, b = p.b, n = p.n + n]];
            return Ok[0];
        };
        // keep Delete before Insert inside a change
        if[p.kind == INSERT && kind == DELETE] {
            mut q = Edit[kind = DELETE, a = a, b = p.b, n = n];
            if[c > 1] {
                expr pp = d.edits.get[c - 2];
                if[pp.kind == DELETE] {
                    set q = Edit[kind = DELETE, a = pp.a, b = pp.b, n = pp.n + n];
                    d.edits.put[c - 2, q];
                    d.edits.put[c - 1, Edit[kind = INSERT, a = a + n, b = p.b, n = p.n]];
                    return Ok[0];
                };
            };
            d.edits.put[c - 1, q];
            d.edits.push[Edit[kind = INSERT, a = a + n, b = p.b, n = p.n]]?;
            return Ok[0];
        };
    };
    d.edits.push[Edit[kind = kind, a = a, b = b, n = n]]?;
    return Ok[0];
}

// the diff of a[a0, a1) and b[b0, b1), appended to d.edits
private func compare[
    d: script,
    sa: str,
    sb: str,
    a00: i64,
    a11: i64,
    b00: i64,
    b11: i64,
] return[i64!errors::CoreError] {
    mut a0 = a00;
    mut a1 = a11;
    mut b0 = b00;
    mut b1 = b11;
    // common prefix and suffix
    expr p0 = a0;
    limit[a0 < a1 && b0 < b1 && same[d, sa, sb, a0, b0]] {
        set a0 += 1;
        set b0 += 1;
    };
    add[d, EQUAL, p0, b0 - (a0 - p0), a0 - p0]?;
    mut suf = 0;
    limit[a1 > a0 && b1 > b0 && same[d, sa, sb, a1 - 1, b1 - 1]] {
        set a1 -= 1;
        set b1 -= 1;
        set suf += 1;
    };
    if[a0 == a1] {
        add[d, INSERT, a0, b0, b1 - b0]?;
    } else {
        if[b0 == b1] {
            add[d, DELETE, a0, b0, a1 - a0]?;
        } else {
            mut sn: array[i64, 4];
            middle_snake[d, sa, sb, a0, a1, b0, b1, sn[..]]?;
            compare[d, sa, sb, a0, sn[0], b0, sn[1]]?;
            add[d, EQUAL, sn[0], sn[1], sn[2] - sn[0]]?;
            compare[d, sa, sb, sn[2], a1, sn[3], b1]?;
        };
    };
    add[d, EQUAL, a1, b1, suf]?;
    return Ok[0];
}

// a snake [x, y] -> [u, v] (absolute lines) on an optimal path through the
// middle of the edit graph of a[a0, a1) and b[b0, b1)
private func middle_snake[
    d: script,
    sa: str,
    sb: str,
    a0: i64,
    a1: i64,
    b0: i64,
    b1: i64,
    out: mut slice[i64],
] return[i64!errors::CoreError] {
    expr n     = a1 - a0;
    expr m     = b1 - b0;
    expr delta = n - m;
    expr odd   = (delta & 1) != 0;
    expr dmax  = (n + m + 1) / 2;
    expr off   = dmax + 1;
    expr size  = 2 * dmax + 3;
    limit[d.vf.count[] < size] {
        d.vf.push[0]?;
        d.vb.push[0]?;
    };
    d.vf.put[off + 1, 0];
    d.vb.put[off + 1, 0];
    over[dd = 0 until dmax + 1] {
        mut k = 0 - dd;
        limit[k <= dd][k += 2] {
            mut x = 0;
            if[k == 0 - dd || (k != dd && d.vf.get[off + k - 1] < d.vf.get[off + k + 1])] {
                set x = d.vf.get[off + k + 1];
            } else {
                set x = d.vf.get[off + k - 1] + 1;
            };
            mut y   = x - k;
            expr x0 = x;
            expr y0 = y;
            limit[x < n && y < m && same[d, sa, sb, a0 + x, b0 + y]] {
                set x += 1;
                set y += 1;
            };
            d.vf.put[off + k, x];
            expr c = delta - k;
            if[odd && c >= 1 - dd && c <= dd - 1 && x + d.vb.get[off + c] >= n] {
                set out[0] = a0 + x0;
                set out[1] = b0 + y0;
                set out[2] = a0 + x;
                set out[3] = b0 + y;
                return Ok[0];
            };
        };
        set k = 0 - dd;
        limit[k <= dd][k += 2] {
            mut x = 0;
            if[k == 0 - dd || (k != dd && d.vb.get[off + k - 1] < d.vb.get[off + k + 1])] {
                set x = d.vb.get[off + k + 1];
            } else {
                set x = d.vb.get[off + k - 1] + 1;
            };
            mut y   = x - k;
            expr x0 = x;
            expr y0 = y;
            limit[x < n && y < m && same[d, sa, sb, a1 - 1 - x, b1 - 1 - y]] {
                set x += 1;
                set y += 1;
            };
            d.vb.put[off + k, x];
            expr c = delta - k;
            if[!odd && c >= 0 - dd && c <= dd && x + d.vf.get[off + c] >= n] {
                set out[0] = a1 - x;
                set out[1] = b1 - y;
                set out[2] = a1 - x0;
                set out[3] = b1 - y0;
                return Ok[0];
            };
        };
    };
    // unreachable for non-empty inputs: treat everything as changed
    set out[0] = a0;
    set out[1] = b0;
    set out[2] = a0;
    set out[3] = b0;
    return Ok[0];
}

// the line diff of a and b; pass the same two texts to unified[]
func lines[a: str, b: str] return[script!errors::CoreError] {
    expr la = split[a]?;
    expr lb = split[b]?;
    mut d = script[
        edits = vector::vector_new[Edit][heap::default_allocator[]],
        la = la,
        lb = lb,
        vf = vector::vector_new[i64][heap::default_allocator[]],
        vb = vector::vector_new[i64][heap::default_allocator[]],
    ];
    compare[d, a, b, 0, la.count[], 0, lb.count[]]?;
    return Ok[d];
}
