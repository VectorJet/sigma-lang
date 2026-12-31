/*
 * std/text/patch — apply edits to a text: a unified diff, the apply_patch
 * format coding agents write, and search-and-replace. All three find their
 * place by the lines around it, forgiving in turn trailing spaces, leading
 * spaces, and typographic quotes and dashes.
 *
 *   mut out = text::builder_new[heap::default_allocator[]];
 *   mut bad: i64 = 0;
 *   patch::unified[src, diff, out, addr[bad]]?;    // bad: the failed hunk
 *
 *   mut plan = patch::parse[text]?;                 // *** Begin Patch ...
 *   over[i = 0 until plan.count[]] {
 *       expr f = plan.get[i];                       // f.kind: ADD, DELETE, UPDATE
 *       expr name = patch::path[text, f];
 *       patch::apply[src, text, f, out, addr[bad]]?;
 *   };
 *
 *   patch::replace[src, old, new, false, out]?;     // old must occur once
 */

mode[functional];

use[std::alloc::heap];
use[std::collections::text];
use[std::collections::vector];

errset PatchError {
    NotFound;  // the lines to change are not in the text
    Ambiguous; // search-and-replace: they occur more than once
    Malformed; // not a patch of this format
    OutOfMemory;
}

const ADD: i64    = 0;
const DELETE: i64 = 1;
const UPDATE: i64 = 2;

// one file of an apply_patch: offsets into the patch text
store File {
    mut kind:     i64; // ADD, DELETE or UPDATE
    mut name:     i64;
    mut name_to:  i64;
    mut moved:    i64; // "*** Move to:" path, or -1
    mut moved_to: i64;
    mut body:     i64; // the lines between this file's header and the next
    mut body_to:  i64;
}

// ---- lines -----------------------------------------------------------------------------------------------

// where the line at `at` ends: before its '\n', and before a '\r' there
private func line_end[s: str, at: i64] return[i64] {
    mut e = at;
    limit[e < (s.len as i64) && s[e] != 10][e += 1] {};
    return e;
}

private func next_line[s: str, at: i64] return[i64] {
    expr e = line_end[s, at];
    if[e < (s.len as i64)] {
        return e + 1;
    };
    return e;
}

// without the '\r' of a CRLF line
private func chomp[s: str, from: i64, to: i64] return[i64] {
    if[to > from && s[to - 1] == 13] {
        return to - 1;
    };
    return to;
}

private func starts[s: str, at: i64, p: str] return[bool] {
    if[at + (p.len as i64) > (s.len as i64)] {
        return false;
    };
    over[i = 0 until p.len] {
        if[s[at + i as i64] != p[i]] {
            return false;
        };
    };
    return true;
}

private func is_blank[c: u8] return[bool] {
    return c == 32 || c == 9 || c == 13;
}

// the next byte to compare at level 3: the ASCII a typographic character
// stands for, and how many bytes it takes, as (ascii << 8) | length
private func plain[s: str, at: i64, to: i64] return[i64] {
    expr c = s[at] as i64;
    if[c == 0xC2 && at + 1 < to && s[at + 1] == 0xA0] {
        return (32 << 8) | 2; // no-break space
    };
    if[c == 0xE2 && at + 2 < to && s[at + 1] == 0x80] {
        expr d = s[at + 2] as i64;
        if[d >= 0x90 && d <= 0x95] {
            return (45 << 8) | 3; // dashes
        };
        if[d >= 0x98 && d <= 0x9B] {
            return (39 << 8) | 3; // single quotes
        };
        if[d >= 0x9C && d <= 0x9F] {
            return (34 << 8) | 3; // double quotes
        };
    };
    if[c == 0xE2 && at + 2 < to && s[at + 1] == 0x88 && s[at + 2] == 0x92] {
        return (45 << 8) | 3; // minus sign
    };
    return (c << 8) | 1;
}

// are a[af..at) and b[bf..bt) the same line, as strictly as `level` asks:
// 0 exactly, 1 but for trailing blanks, 2 but for leading ones too, 3 also
// reading typographic punctuation as ASCII
private func same_line[a: str, af: i64, at: i64, b: str, bf: i64, bt: i64, level: i64] return[bool] {
    mut i  = af;
    mut ie = chomp[a, af, at];
    mut j  = bf;
    mut je = chomp[b, bf, bt];
    if[level >= 1] {
        limit[ie > i && is_blank[a[ie - 1]]][ie -= 1] {};
        limit[je > j && is_blank[b[je - 1]]][je -= 1] {};
    };
    if[level >= 2] {
        limit[i < ie && is_blank[a[i]]][i += 1] {};
        limit[j < je && is_blank[b[j]]][j += 1] {};
    };
    if[level < 3] {
        if[ie - i != je - j] {
            return false;
        };
        limit[i < ie][i += 1] {
            if[a[i] != b[j]] {
                return false;
            };
            set j += 1;
        };
        return true;
    };
    limit[i < ie && j < je] {
        expr x = plain[a, i, ie];
        expr y = plain[b, j, je];
        if[(x >> 8) != (y >> 8)] {
            return false;
        };
        set i += x & 255;
        set j += y & 255;
    };
    return i == ie && j == je;
}

// ---- the source and a hunk -------------------------------------------------------------------------------

// the text being patched, by line: starts[i] .. starts[i + 1]
store Source {
    mut at: vector::vector[i64];

    op count[self: Source] return[i64] {
        return self.at.count[] - 1;
    }

    op from[self: Source, i: i64] return[i64] {
        return self.at.get[i];
    }

    // where line i ends, before its '\n'
    op to[self: Source, src: str, i: i64] return[i64] {
        expr e = self.at.get[i + 1];
        if[e > self.at.get[i] && src[e - 1] == 10] {
            return e - 1;
        };
        return e;
    }

    op deinit[self: Source] {
        self.at.deinit[];
    }
}

private func push[v: vector::vector[i64], x: i64] return[i64!PatchError] {
    match v.push[x] {
        Ok[n] => { return Ok[x]; },
        Err[e] => { return Err[PatchError.OutOfMemory]; },
    };
}

private func split[src: str] return[Source!PatchError] {
    mut s  = Source[at = vector::vector_new[i64][heap::default_allocator[]]];
    mut at = 0;
    push[s.at, 0]?;
    limit[at < (src.len as i64)] {
        set at = next_line[src, at];
        push[s.at, at]?;
    };
    return Ok[s];
}

// The lines of one hunk, as (kind, from, to) triples into the patch text:
// kind ' ', '-' or '+'.
store Hunk {
    mut lines: vector::vector[i64];
    mut old:   vector::vector[i64]; // indexes of its ' ' and '-' lines

    op clear[self: Hunk] {
        self.lines.clear[];
        self.old.clear[];
    }

    op deinit[self: Hunk] {
        self.lines.deinit[];
        self.old.deinit[];
    }
}

private func hunk_new[] return[Hunk] {
    return Hunk[
        lines = vector::vector_new[i64][heap::default_allocator[]],
        old = vector::vector_new[i64][heap::default_allocator[]],
    ];
}

private func add_line[h: Hunk, kind: i64, from: i64, to: i64] return[i64!PatchError] {
    if[kind != 43] {
        push[h.old, h.lines.count[]]?;
    };
    push[h.lines, kind]?;
    push[h.lines, from]?;
    return push[h.lines, to];
}

// does the hunk's old side sit at source line `at`?
private func fits[src: str, s: Source, patch: str, h: Hunk, at: i64, level: i64] return[bool] {
    over[i = 0 until h.old.count[]] {
        expr k    = h.old.get[i as i64];
        expr line = at + i as i64;
        if[!same_line[src, s.from[line], s.to[src, line], patch, h.lines.get[k + 1], h.lines.get[k + 2], level]] {
            return false;
        };
    };
    return true;
}

// where the hunk goes, from line `start` on: the strictest match, nearest to
// line `hint` when one is given (>= 0); -1 when none
private func seek[src: str, s: Source, patch: str, h: Hunk, start: i64, hint: i64] return[i64] {
    expr last = s.count[] - h.old.count[];
    mut level = 0;
    limit[level < 4][level += 1] {
        mut best = 0 - 1;
        mut at   = start;
        limit[at <= last][at += 1] {
            if[fits[src, s, patch, h, at, level]] {
                if[hint < 0] {
                    return at;
                };
                if[best < 0 || abs[at - hint] < abs[best - hint]] {
                    set best = at;
                };
            };
        };
        if[best >= 0] {
            return best;
        };
    };
    return 0 - 1;
}

private func abs[x: i64] return[i64] {
    if[x < 0] {
        return 0 - x;
    };
    return x;
}

private func put[out: inout text::builder, s: str] return[i64!PatchError] {
    match out.append[s] {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[PatchError.OutOfMemory]; },
    };
}

// source lines from .. to, as they are
private func copy_lines[src: str, s: Source, from: i64, to: i64, out: inout text::builder] return[i64!PatchError] {
    if[to <= from] {
        return Ok[0];
    };
    return put[out, src[s.from[from] until s.from[to]]];
}

// write hunk h over the source at line `at`; `crlf`: end added lines so
private func emit[
    src: str,
    s: Source,
    patch: str,
    h: Hunk,
    at: i64,
    crlf: bool,
    out: inout text::builder,
] return[i64!PatchError] {
    mut line = at;
    mut k    = 0;
    limit[k < h.lines.count[]][k += 3] {
        expr kind = h.lines.get[k];
        if[kind == 43] {
            // an added line after a last line that had no newline
            if[out.count[] > 0 && !ends_line[out]] {
                put[out, "\n"]?;
            };
            expr from = h.lines.get[k + 1];
            put[out, patch[from until chomp[patch, from, h.lines.get[k + 2]]]]?;
            if[crlf] {
                put[out, "\r\n"]?;
            } else {
                put[out, "\n"]?;
            };
            continue;
        };
        if[kind == 32] {
            copy_lines[src, s, line, line + 1, out]?;
        };
        set line += 1;
    };
    return Ok[line];
}

private func ends_line[out: inout text::builder] return[bool] {
    expr all = out.as_str[];
    return all.len > 0 && all[all.len - 1] == 10;
}

private func uses_crlf[src: str] return[bool] {
    expr e = line_end[src, 0];
    return e < (src.len as i64) && e > 0 && src[e - 1] == 13;
}

// take the final newline (and '\r') off out
private func drop_newline[out: inout text::builder] {
    if[ends_line[out]] {
        mut n = out.count[] - 1;
        if[n > 0 && out.as_str[][(n - 1) as u64] == 13] {
            set n -= 1;
        };
        out.rewind[n];
    };
}

// ---- unified diff ----------------------------------------------------------------------------------------

// the number at deref[at], leaving it past the digits
private func number[s: str, at: noescape ptr[i64]] return[i64] {
    mut v = 0;
    mut i = deref[at];
    limit[i < (s.len as i64) && s[i] >= 48 && s[i] <= 57][i += 1] {
        set v = v * 10 + (s[i] as i64) - 48;
    };
    set deref[at] = i;
    return v;
}

// Apply a unified diff of one file to src, writing the result to out; the
// count of hunks applied. A hunk that does not fit where it says is looked
// for nearby; on failure `failed` is its number, from 1.
func unified[src: str, patch: str, out: inout text::builder, failed: noescape ptr[i64]] return[i64!PatchError] {
    mut s    = split[src]?;
    mut h    = hunk_new[];
    expr res = unified_run[src, s, patch, h, out, failed];
    h.deinit[];
    s.deinit[];
    return res;
}

private func unified_run[
    src: str,
    s: Source,
    patch: str,
    h: Hunk,
    out: inout text::builder,
    failed: noescape ptr[i64],
] return[i64!PatchError] {
    expr crlf         = uses_crlf[src];
    mut at            = 0;
    mut done          = 0; // source lines written or replaced
    mut hunks         = 0;
    mut shift         = 0; // how far the last hunk was from where it said
    mut strip         = false;
    set deref[failed] = 0;
    limit[at < (patch.len as i64)] {
        if[!starts[patch, at, "@@ -"]] {
            set at = next_line[patch, at];
            continue;
        };
        mut p      = at + 4;
        expr first = number[patch, addr[p]];
        mut old    = 1;
        if[p < (patch.len as i64) && patch[p] == 44] {
            set p += 1;
            set old = number[patch, addr[p]];
        };
        limit[p < (patch.len as i64) && patch[p] != 43 && patch[p] != 10][p += 1] {};
        set p += 1;
        number[patch, addr[p]];
        mut new = 1;
        if[p < (patch.len as i64) && patch[p] == 44] {
            set p += 1;
            set new = number[patch, addr[p]];
        };
        set at = next_line[patch, at];
        h.clear[];
        mut olds = old;
        mut news = new;
        mut kind = 0;
        limit[at < (patch.len as i64) && (olds > 0 || news > 0 || patch[at] == 92)] {
            expr e = line_end[patch, at];
            if[patch[at] == 92] {
                // "\ No newline at end of file", after a line of the new side
                if[kind != 45] {
                    set strip = true;
                };
                set at = next_line[patch, at];
                continue;
            };
            mut from = at + 1;
            set kind = patch[at] as i64;
            if[e == at || patch[at] == 13] {
                // an empty context line without its space
                set kind = 32;
                set from = at;
            };
            if[kind != 32 && kind != 43 && kind != 45] {
                return Err[PatchError.Malformed];
            };
            add_line[h, kind, from, e]?;
            if[kind != 43] {
                set olds -= 1;
            };
            if[kind != 45] {
                set news -= 1;
            };
            set at = next_line[patch, at];
        };
        // a hunk with no old lines goes after line `first`
        mut hint = first - 1;
        if[old == 0] {
            set hint = first;
        };
        set hint  = max_of[0, hint + shift];
        mut where = hint;
        if[h.old.count[] > 0] {
            set where = seek[src, s, patch, h, done, hint];
        };
        if[where < done || where > s.count[]] {
            set deref[failed] = hunks + 1;
            return Err[PatchError.NotFound];
        };
        set shift += where - hint;
        copy_lines[src, s, done, where, out]?;
        set done = emit[src, s, patch, h, where, crlf, out]?;
        set hunks += 1;
    };
    if[hunks == 0] {
        return Err[PatchError.Malformed];
    };
    copy_lines[src, s, done, s.count[], out]?;
    if[strip && done == s.count[]] {
        drop_newline[out];
    };
    return Ok[hunks];
}

private func max_of[a: i64, b: i64] return[i64] {
    if[a > b] {
        return a;
    };
    return b;
}

// ---- apply_patch -----------------------------------------------------------------------------------------

// the files of an apply_patch text
store Plan {
    mut files: vector::vector[File];

    op count[self: Plan] return[i64] {
        return self.files.count[];
    }

    op get[self: Plan, i: i64] return[File] {
        return self.files.get[i];
    }

    op deinit[self: Plan] {
        self.files.deinit[];
    }
}

func path[patch: str, f: File] return[str] {
    return patch[(f.name as u64) until (f.name_to as u64)];
}

// where an update moves its file, "" when it stays
func move_to[patch: str, f: File] return[str] {
    if[f.moved < 0] {
        return "";
    };
    return patch[(f.moved as u64) until (f.moved_to as u64)];
}

// read "*** Begin Patch" ... "*** End Patch" (text around it is ignored)
func parse[patch: str] return[Plan!PatchError] {
    mut plan     = Plan[files = vector::vector_new[File][heap::default_allocator[]]];
    mut at       = 0;
    mut in_patch = false;
    mut open     = false;
    mut f        = File[kind = 0, name = 0, name_to = 0, moved = 0 - 1, moved_to = 0, body = 0, body_to = 0];
    limit[at < (patch.len as i64)] {
        expr e    = chomp[patch, at, line_end[patch, at]];
        expr next = next_line[patch, at];
        if[!in_patch] {
            set in_patch = starts[patch, at, "*** Begin Patch"];
            set at       = next;
            continue;
        };
        mut kind = 0 - 1;
        mut name = 0;
        if[starts[patch, at, "*** Add File: "]] {
            set kind = ADD;
            set name = at + 14;
        } elif[starts[patch, at, "*** Delete File: "]] {
            set kind = DELETE;
            set name = at + 17;
        } elif[starts[patch, at, "*** Update File: "]] {
            set kind = UPDATE;
            set name = at + 17;
        };
        expr end = starts[patch, at, "*** End Patch"];
        if[kind >= 0 || end] {
            if[open] {
                set f.body_to = at;
                keep[plan.files, f]?;
            };
            if[end] {
                return Ok[plan];
            };
            set f = File[
                kind = kind,
                name = name,
                name_to = e,
                moved = 0 - 1,
                moved_to = 0,
                body = next,
                body_to = next,
            ];
            set open = true;
        } elif[open && starts[patch, at, "*** Move to: "] && at == f.body] {
            set f.moved    = at + 13;
            set f.moved_to = e;
            set f.body     = next;
        } elif[!open] {
            plan.deinit[];
            return Err[PatchError.Malformed];
        };
        set at = next;
    };
    plan.deinit[];
    return Err[PatchError.Malformed];
}

private func keep[v: vector::vector[File], f: File] return[i64!PatchError] {
    match v.push[f] {
        Ok[n] => { return Ok[0]; },
        Err[e] => { return Err[PatchError.OutOfMemory]; },
    };
}

// Write what file f of the patch makes of src (ignored for ADD; DELETE
// writes nothing); the count of hunks. On failure `failed` is the hunk.
func apply[
    src: str,
    patch: str,
    f: File,
    out: inout text::builder,
    failed: noescape ptr[i64],
] return[i64!PatchError] {
    set deref[failed] = 0;
    if[f.kind == DELETE] {
        return Ok[0];
    };
    if[f.kind == ADD] {
        mut at = f.body;
        limit[at < f.body_to] {
            expr e = line_end[patch, at];
            if[patch[at] != 43] {
                return Err[PatchError.Malformed];
            };
            put[out, patch[at + 1 until chomp[patch, at + 1, e]]]?;
            put[out, "\n"]?;
            set at = next_line[patch, at];
        };
        return Ok[1];
    };
    mut s    = split[src]?;
    mut h    = hunk_new[];
    expr res = update[src, s, patch, f, h, out, failed];
    h.deinit[];
    s.deinit[];
    return res;
}

// the hunks of an update
private func update[
    src: str,
    s: Source,
    patch: str,
    f: File,
    h: Hunk,
    out: inout text::builder,
    failed: noescape ptr[i64],
] return[i64!PatchError] {
    expr crlf = uses_crlf[src];
    mut at    = f.body;
    mut done  = 0;
    mut hunks = 0;
    limit[at < f.body_to] {
        // "@@" or "@@ a line above the change", possibly several
        mut start    = done;
        mut anchored = false;
        limit[at < f.body_to && starts[patch, at, "@@"]] {
            mut from = at + 2;
            expr e   = line_end[patch, at];
            if[from < e && patch[from] == 32] {
                set from += 1;
            };
            if[chomp[patch, from, e] > from] {
                expr found = find_line[src, s, patch, from, e, start];
                if[found < 0] {
                    set deref[failed] = hunks + 1;
                    return Err[PatchError.NotFound];
                };
                set start    = found + 1;
                set anchored = true;
            };
            set at = next_line[patch, at];
        };
        h.clear[];
        mut at_end = false;
        limit[at < f.body_to && !starts[patch, at, "@@"]] {
            expr e = line_end[patch, at];
            if[starts[patch, at, "*** End of File"]] {
                set at_end = true;
                set at     = next_line[patch, at];
                break;
            };
            mut from = at + 1;
            mut kind = patch[at] as i64;
            if[e == at || patch[at] == 13] {
                set kind = 32;
                set from = at;
            };
            if[kind != 32 && kind != 43 && kind != 45] {
                return Err[PatchError.Malformed];
            };
            add_line[h, kind, from, e]?;
            set at = next_line[patch, at];
        };
        if[h.lines.count[] == 0] {
            continue;
        };
        mut where = 0 - 1;
        if[h.old.count[] == 0] {
            // only additions: after the anchor line, or at the end
            set where = s.count[];
            if[anchored] {
                set where = start;
            };
        } else {
            if[at_end] {
                expr last = s.count[] - h.old.count[];
                if[last >= start] {
                    set where = seek[src, s, patch, h, last, 0 - 1];
                };
            };
            if[where < 0] {
                set where = seek[src, s, patch, h, start, 0 - 1];
            };
        };
        if[where < done] {
            set deref[failed] = hunks + 1;
            return Err[PatchError.NotFound];
        };
        copy_lines[src, s, done, where, out]?;
        set done = emit[src, s, patch, h, where, crlf, out]?;
        set hunks += 1;
    };
    copy_lines[src, s, done, s.count[], out]?;
    // keep the file's habit about a final newline
    if[src.len > 0 && src[src.len - 1] != 10] {
        drop_newline[out];
    };
    return Ok[hunks];
}

private func find_line[src: str, s: Source, patch: str, from: i64, to: i64, start: i64] return[i64] {
    mut level = 0;
    limit[level < 4][level += 1] {
        mut i = start;
        limit[i < s.count[]][i += 1] {
            if[same_line[src, s.from[i], s.to[src, i], patch, from, to, level]] {
                return i;
            };
        };
    };
    return 0 - 1;
}

// ---- search and replace ----------------------------------------------------------------------------------

private func match_at[src: str, at: i64, old: str] return[bool] {
    return starts[src, at, old];
}

private func leading[s: str, from: i64, to: i64] return[i64] {
    mut i = from;
    limit[i < to && (s[i] == 32 || s[i] == 9)][i += 1] {};
    return i - from;
}

/*
 * Replace `old` with `new` in src: its one occurrence, or every one when
 * `all`; the count replaced. When `old` is nowhere byte for byte, its lines
 * are matched with blanks and punctuation forgiven, and `new` is indented as
 * the text found is.
 */
func replace[
    src: str,
    old: str,
    new: str,
    all: bool,
    out: inout text::builder,
] return[i64!PatchError] {
    if[old.len == 0] {
        return Err[PatchError.Malformed];
    };
    mut count = 0;
    mut at    = 0;
    limit[at + (old.len as i64) <= (src.len as i64)] {
        if[match_at[src, at, old]] {
            set count += 1;
            set at += old.len as i64;
        } else {
            set at += 1;
        };
    };
    if[count > 1 && !all] {
        return Err[PatchError.Ambiguous];
    };
    if[count > 0] {
        mut from = 0;
        set at   = 0;
        limit[at + (old.len as i64) <= (src.len as i64)] {
            if[match_at[src, at, old]] {
                put[out, src[from until at]]?;
                put[out, new]?;
                set at += old.len as i64;
                set from = at;
            } else {
                set at += 1;
            };
        };
        put[out, src[from until src.len as i64]]?;
        return Ok[count];
    };
    mut s    = split[src]?;
    mut h    = hunk_new[];
    expr res = replace_lines[src, s, old, new, all, h, out];
    h.deinit[];
    s.deinit[];
    return res;
}

private func replace_lines[
    src: str,
    s: Source,
    old: str,
    new: str,
    all: bool,
    h: Hunk,
    out: inout text::builder,
] return[i64!PatchError] {
    mut at = 0;
    limit[at < (old.len as i64)] {
        add_line[h, 45, at, line_end[old, at]]?;
        set at = next_line[old, at];
    };
    expr n     = h.old.count[];
    expr first = seek[src, s, old, h, 0, 0 - 1];
    if[first < 0] {
        return Err[PatchError.NotFound];
    };
    if[!all && seek[src, s, old, h, first + 1, 0 - 1] >= 0] {
        return Err[PatchError.Ambiguous];
    };
    mut done  = 0;
    mut where = first;
    mut count = 0;
    limit[where >= 0] {
        copy_lines[src, s, done, where, out]?;
        // shift new's indentation by what the first line's differs
        expr have = leading[src, s.from[where], s.to[src, where]];
        expr want = leading[old, 0, line_end[old, 0]];
        mut p     = 0;
        limit[p < (new.len as i64)] {
            expr e   = next_line[new, p];
            mut skip = 0;
            if[have > want && line_end[new, p] > p] {
                put[out, src[s.from[where] until s.from[where] + have - want]]?;
            } elif[want > have] {
                set skip = min_of[want - have, leading[new, p, line_end[new, p]]];
            };
            put[out, new[p + skip until e]]?;
            set p = e;
        };
        set done = where + n;
        // the matched lines' own newline, unless new brought one
        if[!ends_line[out] && src[s.from[done] - 1] == 10] {
            put[out, "\n"]?;
        };
        set count += 1;
        set where = seek[src, s, old, h, done, 0 - 1];
    };
    copy_lines[src, s, done, s.count[], out]?;
    return Ok[count];
}

private func min_of[a: i64, b: i64] return[i64] {
    if[a < b] {
        return a;
    };
    return b;
}
