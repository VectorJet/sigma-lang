/*
 * std/fs/ignore — gitignore rules and gitignore-aware tree walking, for
 * workspace search and indexing.
 *
 *   mut ig = ignore::new[heap::default_allocator[]];
 *   ig.add_text["", "*.o\n/build/\n!keep.o\n"]?;     // rules of the root .gitignore
 *   ig.is_ignored["src/x.o", false];                 // true
 *
 *   // every non-ignored file under ".", reading each .gitignore on the way
 *   // (and .git/info/exclude), as newline-separated paths in walk order
 */
//   expr files = ignore::glob[".", "**/*.sig", ignore::DEFAULT]?;
/*
 *
 * Rules follow gitignore(5): '#' comments, blank lines, trailing spaces
 * (unless escaped), '!' negation (the last matching rule wins), a trailing
 * '/' for directories only, a '/' at the start or middle anchoring the
 * pattern to the .gitignore's directory (else it matches a name at any
 * depth below it), '*', '?', '[...]' (not matching '/'), and '**' as a whole
 */
// component: leading "**/", trailing "/**" and "/**/" (any directories).
/*
 * As in git, nothing inside an ignored directory can be re-included.
 * Paths given to the matcher are relative to the root, '/'-separated, with
 * no leading "./".
 *
 */
mode[functional];

use[std::alloc::allocator];
use[std::alloc::heap];
use[std::core::strings];
use[std::collections::vector];
use[std::collections::text];
use[std::fs::error];
use[std::fs::dir];
use[std::fs::file];
use[std::fs::stat];

// walk flags
const READ_GITIGNORE: i64 = 1;  // read .gitignore in every directory
const READ_EXCLUDE: i64   = 2;  // read <root>/.git/info/exclude
const SKIP_HIDDEN: i64    = 4;  // leave out names starting with '.'
const SKIP_GIT: i64       = 8;  // leave out .git directories
const DIRS: i64           = 16; // list directories too (with a trailing '/')
const DEFAULT: i64        = 11; // READ_GITIGNORE | READ_EXCLUDE | SKIP_GIT

// rule flags
const NEGATE: i64   = 1;
const DIR_ONLY: i64 = 2;
const ANCHORED: i64 = 4;

// match results
const NONE: i64    = 0;
const IGNORE: i64  = 1;
const INCLUDE: i64 = 2; // a '!' rule matched last

const PATH_MAX: i64 = 4096;

// a set of rules; pattern and base bytes are copied in
store ignore {
    mut buf:   vector::vector[u8];
    mut rules: vector::vector[i64]; // 5 per rule: pattern start/end, base start/end, flags

    op deinit[self: ignore] {
        self.buf.deinit[];
        self.rules.deinit[];
    }

    op count[self: ignore] return[i64] {
        return self.rules.count[] / 5;
    }

    // drop rules added after count n (a checkpoint from count[])
    op truncate[self: ignore, n: i64] {
        if[n >= self.count[]] {
            return;
        };
        expr keep_buf = self.rules.get[5 * n];
        limit[self.rules.count[] > 5 * n] {
            self.rules.pop[];
        };
        limit[self.buf.count[] > keep_buf] {
            self.buf.pop[];
        };
    }

    // one gitignore line, from the .gitignore in directory base ("" = root)
    op add_line[self: ignore, base: str, line0: str] return[i64!error::IOError] {
        mut s = 0;
        mut e = strings::len[line0];
        if[e > 0 && line0[e - 1] == 13] {
            set e -= 1;
        };
        if[e == 0 || line0[0] == 35] {
            return Ok[0];
        };
        // trailing spaces, unless backslash-escaped
        limit[e > 0 && line0[e - 1] == 32 && !(e >= 2 && line0[e - 2] == 92)] {
            set e -= 1;
        };
        mut flags = 0;
        if[e > s && line0[s] == 33] {
            set flags = flags | NEGATE;
            set s += 1;
        };
        if[e > s && line0[e - 1] == 47] {
            set flags = flags | DIR_ONLY;
            set e -= 1;
        };
        if[e <= s] {
            return Ok[0];
        };
        mut i = s;
        limit[i < e] {
            if[line0[i] == 47] {
                set flags = flags | ANCHORED;
            };
            set i += 1;
        };
        if[line0[s] == 47] {
            set s += 1;
        };
        expr ps = self.buf.count[];
        self.copy_in[line0[s until e] as str]?;
        expr bs = self.buf.count[];
        mut bn  = strings::len[base];
        mut b0  = 0;
        if[bn >= 2 && base[0] == 46 && base[1] == 47] {
            set b0 = 2;
        };
        if[bn == 1 && base[0] == 46] {
            set b0 = 1;
        };
        limit[bn > b0 && base[bn - 1] == 47] {
            set bn -= 1;
        };
        self.copy_in[base[b0 until bn] as str]?;
        self.push_rule[ps, bs, bs, self.buf.count[], flags]?;
        return Ok[1];
    }

    // every line of a .gitignore text
    op add_text[self: ignore, base: str, body: str] return[i64!error::IOError] {
        expr n = strings::len[body];
        mut at = 0;
        mut k  = 0;
        limit[at < n] {
            mut e = at;
            limit[e < n && body[e] != 10] {
                set e += 1;
            };
            set k += self.add_line[base, body[at until e] as str]?;
            set at = e + 1;
        };
        return Ok[k];
    }

    // the rules of a file on disk (a missing file adds none)
    op add_file[self: ignore, base: str, path: str] return[i64!error::IOError] {
        match file::load[path] {
            Ok[body] => {
                expr r = self.add_text[base, body[..]];
                text::free[body];
                return r;
            },
            Err[e] => {
                if[e == error::IOError.NotFound || e == error::IOError.NotADirectory] {
                    return Ok[0];
                };
                return Err[e];
            },
        };
    }

    internal op copy_in[self: ignore, s: str] return[i64!error::IOError] {
        over[i = 0 until strings::len[s]] {
            match self.buf.push[s[i]] {
                Ok[_] => {},
                Err[e] => { return Err[error::IOError.OutOfMemory]; },
            };
        };
        return Ok[0];
    }

    internal op push_rule[self: ignore, ps: i64, pe: i64, bs: i64, be: i64, flags: i64] return[i64!error::IOError] {
        expr vals: array[i64, 5] = [ps, pe, bs, be, flags];
        over[i = 0 until 5] {
            match self.rules.push[vals[i]] {
                Ok[_] => {},
                Err[e] => { return Err[error::IOError.OutOfMemory]; },
            };
        };
        return Ok[0];
    }

    // NONE, IGNORE or INCLUDE for path itself (its parents not considered)
    op match_path[self: ignore, path: str, is_dir: bool] return[i64] {
        mut r = self.count[] - 1;
        limit[r >= 0][r -= 1] {
            expr flags = self.rules.get[5 * r + 4];
            if[(flags & DIR_ONLY) != 0 && !is_dir] {
                continue;
            };
            expr bs = self.rules.get[5 * r + 2];
            expr be = self.rules.get[5 * r + 3];
            mut sub = 0;
            if[be > bs] {
                // path must lie under base
                expr bl = be - bs;
                if[strings::len[path] <= bl || path[bl] != 47] {
                    continue;
                };
                mut same = true;
                over[k = 0 until bl] {
                    if[path[k] != self.buf.get[bs + k]] {
                        set same = false;
                        break;
                    };
                };
                if[!same] {
                    continue;
                };
                set sub = bl + 1;
            };
            mut from = sub;
            if[(flags & ANCHORED) == 0] {
                expr n = strings::len[path];
                mut k  = n - 1;
                limit[k >= sub && path[k] != 47] {
                    set k -= 1;
                };
                set from = k + 1;
            };
            if[wild[self, self.rules.get[5 * r], self.rules.get[5 * r + 1], path, from]] {
                if[(flags & NEGATE) != 0] {
                    return INCLUDE;
                };
                return IGNORE;
            };
        };
        return NONE;
    }

    // is path ignored, itself or through an ignored parent directory?
    op is_ignored[self: ignore, path: str, is_dir: bool] return[bool] {
        expr n = strings::len[path];
        over[k = 0 until n] {
            if[path[k] == 47 && k > 0 && self.match_path[path[0 until k] as str, true] == IGNORE] {
                return true;
            };
        };
        return self.match_path[path, is_dir] == IGNORE;
    }
}

func new[a: allocator::allocator] return[ignore] {
    return ignore[buf = vector::vector_new[u8][a], rules = vector::vector_new[i64][a]];
}

// the pattern bytes m.buf[p, pe) against s[si..] (gitignore wildmatch)
private func wild[m: ignore, p0: i64, pe: i64, s: str, si0: i64] return[bool] {
    mut p  = p0;
    mut si = si0;
    expr n = strings::len[s];
    limit[p < pe] {
        expr c = m.buf.get[p];
        if[c == 42] {
            if[p + 1 < pe && m.buf.get[p + 1] == 42] {
                expr at_start = p == p0 || m.buf.get[p - 1] == 47;
                expr at_end   = p + 2 == pe || m.buf.get[p + 2] == 47;
                if[at_start && at_end] {
                    if[p + 2 == pe] {
                        return true; // trailing "**": everything below
                    };
                    // "**/": zero or more whole directories
                    expr rest = p + 3;
                    mut k     = si;
                    limit {
                        if[wild[m, rest, pe, s, k]] {
                            return true;
                        };
                        limit[k < n && s[k] != 47] {
                            set k += 1;
                        };
                        if[k >= n] {
                            return false;
                        };
                        set k += 1;
                    };
                    return false;
                };
                // a "**" inside a component is a plain '*'
                set p += 1;
            };
            // '*': any run without '/'
            mut k = si;
            limit {
                if[wild[m, p + 1, pe, s, k]] {
                    return true;
                };
                if[k >= n || s[k] == 47] {
                    return false;
                };
                set k += 1;
            };
            return false;
        };
        if[si >= n] {
            return false;
        };
        expr sc = s[si];
        if[c == 63] {
            if[sc == 47] {
                return false;
            };
            set p += 1;
            set si += 1;
            continue;
        };
        if[c == 91] {
            expr r = class_at[m, p + 1, pe, sc];
            if[r == 0] {
                return false;
            };
            if[r > 0 && sc != 47] {
                set p = r;
                set si += 1;
                continue;
            };
            if[r > 0] {
                return false;
            };
            // r < 0: no closing ']', so '[' is literal
            if[sc != 91] {
                return false;
            };
            set p += 1;
            set si += 1;
            continue;
        };
        mut lit = c;
        if[c == 92 && p + 1 < pe] {
            set p += 1;
            set lit = m.buf.get[p];
        };
        if[sc != lit] {
            return false;
        };
        set p += 1;
        set si += 1;
    };
    return si == n;
}

// a bracket class from p (just past '['): the position after ']' when sc is
// in it, 0 when not, -1 when the class never closes
private func class_at[m: ignore, p0: i64, pe: i64, sc: u8] return[i64] {
    mut p   = p0;
    mut neg = false;
    if[p < pe && (m.buf.get[p] == 33 || m.buf.get[p] == 94)] {
        set neg = true;
        set p += 1;
    };
    mut hit   = false;
    mut first = true;
    limit[p < pe] {
        mut c = m.buf.get[p];
        if[c == 93 && !first] {
            if[hit != neg] {
                return p + 1;
            };
            return 0;
        };
        set first = false;
        if[c == 92 && p + 1 < pe] {
            set p += 1;
            set c = m.buf.get[p];
        };
        if[p + 2 < pe && m.buf.get[p + 1] == 45 && m.buf.get[p + 2] != 93] {
            mut hi = m.buf.get[p + 2];
            if[hi == 92 && p + 3 < pe] {
                set hi = m.buf.get[p + 3];
                set p += 1;
            };
            if[sc >= c && sc <= hi] {
                set hit = true;
            };
            set p += 3;
            continue;
        };
        if[sc == c] {
            set hit = true;
        };
        set p += 1;
    };
    return -1;
}

// --- walking ------------------------------------------------------------------

private func put[buf: mut slice[u8], at: i64, s: str] return[i64] {
    expr n = strings::len[s];
    if[at + n >= PATH_MAX] {
        return -1;
    };
    over[i = 0 until n] {
        set buf[at + i] = s[i];
    };
    return at + n;
}

// one directory: path buf[0, len) (rel starts at rel0); out gets each kept
// path (from out0 bytes of buf on)
private func walk_dir[
    ig: ignore,
    filter: ignore,
    use_filter: bool,
    buf: mut slice[u8],
    len: i64,
    rel0: i64,
    out0: i64,
    flags: i64,
    out: inout text::builder,
] return[i64!error::IOError] {
    expr mark = ig.count[];
    if[(flags & READ_GITIGNORE) != 0] {
        expr e = put[buf, len, "/.gitignore"];
        if[e > 0] {
            mut base = "";
            if[len > rel0] {
                set base = buf[rel0 until len] as str;
            };
            ig.add_file[base, buf[0 until e] as str]?;
        };
    };
    mut ds = dir::stream_of_fd[-1];
    match dir::open_stream[buf[0 until len] as str] {
        Ok[s] => { set ds = s; },
        Err[e] => {
            ig.truncate[mark];
            if[e == error::IOError.PermissionDenied || e == error::IOError.NotFound] {
                return Ok[0];
            };
            return Err[e];
        },
    };
    mut count = 0;
    limit[ds.next[]] {
        if[ds.is_dot[]] {
            continue;
        };
        // path + '/' + name
        mut at = len;
        if[!(len == 1 && buf[0] == 47)] {
            set buf[at] = 47;
            set at += 1;
        };
        mut k      = ds.cur + 19;
        expr name0 = at;
        limit[ds.buf[k] != 0 && at < PATH_MAX - 16] {
            set buf[at] = ds.buf[k];
            set at += 1;
            set k += 1;
        };
        if[ds.buf[k] != 0] {
            continue; // too long
        };
        if[(flags & SKIP_HIDDEN) != 0 && buf[name0] == 46] {
            continue;
        };
        mut kind = ds.kind[];
        if[kind == 0] {
            match stat::symlink_metadata[buf[0 until at] as str] {
                Ok[md] => {
                    if[md.is_dir] { set kind = 4; };
                    if[md.is_file] { set kind = 8; };
                    if[md.is_symlink] { set kind = 10; };
                },
                Err[e] => {},
            };
        };
        expr is_dir = kind == 4;
        if[is_dir && (flags & SKIP_GIT) != 0 && at - name0 == 4 && buf[name0] == 46 && buf[name0 + 1] == 103 &&
            buf[name0 + 2] == 105 && buf[name0 + 3] == 116] {
            continue;
        };
        expr rel = buf[rel0 until at] as str;
        if[ig.match_path[rel, is_dir] == IGNORE] {
            continue;
        };
        expr listed = !is_dir || (flags & DIRS) != 0;
        if[listed && (!use_filter || filter.match_path[rel, is_dir] == IGNORE)] {
            match out.append[buf[out0 until at] as str] {
                Ok[_] => {},
                Err[e] => { ds.close[]; return Err[error::IOError.OutOfMemory]; },
            };
            mut tail = "\n";
            if[is_dir] { set tail = "/\n"; };
            match out.append[tail] {
                Ok[_] => {},
                Err[e] => { ds.close[]; return Err[error::IOError.OutOfMemory]; },
            };
            set count += 1;
        };
        if[is_dir] {
            // the stream keeps its own buffer, so recursing is safe
            match walk_dir[ig, filter, use_filter, buf, at, rel0, out0, flags, out] {
                Ok[c] => { set count += c; },
                Err[e] => { ds.close[]; ig.truncate[mark]; return Err[e]; },
            };
        };
    };
    ds.close[];
    ig.truncate[mark];
    return Ok[count];
}

// the non-ignored files under root (and directories, with DIRS) matching
// pattern (gitignore syntax: "*.sig" any depth, "src/**/*.c", "" for all),
// one per line in walk order. Paths are relative when root is ".", else
// root-prefixed. Extra rules in ig apply first (pass ignore::new[..] for
// none); the .gitignore files found are added only for the walk.
func walk_with[root: str, pattern: str, flags: i64, ig: ignore] return[own str!error::IOError] {
    mut buf: array[u8, 4096];
    mut rn = strings::len[root];
    limit[rn > 1 && root[rn - 1] == 47] {
        set rn -= 1;
    };
    if[rn == 0 || rn >= PATH_MAX - 32] {
        return Err[error::IOError.InvalidInput];
    };
    over[i = 0 until rn] {
        set buf[i] = root[i];
    };
    expr dot = rn == 1 && root[0] == 46;
    mut rel0 = rn + 1;
    mut out0 = 0;
    if[dot] {
        set out0 = 2;
    };
    if[rn == 1 && root[0] == 47] {
        set rel0 = 1;
    };
    expr mark = ig.count[];
    if[(flags & READ_EXCLUDE) != 0] {
        expr e = put[buf[..], rn, "/.git/info/exclude"];
        if[e > 0] {
            ig.add_file["", buf[0 until e] as str]?;
        };
    };
    mut filter      = new[heap::default_allocator[]];
    expr use_filter = strings::len[pattern] > 0;
    if[use_filter] {
        match filter.add_line["", pattern] {
            Ok[_] => {},
            Err[e] => { filter.deinit[]; return Err[e]; },
        };
    };
    mut out = text::builder_new[heap::default_allocator[]];
    expr r  = walk_dir[ig, filter, use_filter, buf[..], rn, rel0, out0, flags, out];
    filter.deinit[];
    ig.truncate[mark];
    match r {
        Ok[_] => {},
        Err[e] => { out.release[]; return Err[e]; },
    };
    expr s = out.to_owned[];
    out.release[];
    match s {
        Ok[v] => { return Ok[v]; },
        Err[e] => { return Err[error::IOError.OutOfMemory]; },
    };
}

func glob[root: str, pattern: str, flags: i64] return[own str!error::IOError] {
    mut ig = new[heap::default_allocator[]];
    expr r = walk_with[root, pattern, flags, ig];
    ig.deinit[];
    return r;
}
