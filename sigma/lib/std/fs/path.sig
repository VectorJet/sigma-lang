/*
 * std/fs/path — paths as strings (Rust's std::path, musl's libgen and
 * fnmatch). Everything is lexical: nothing here touches the filesystem (see
 * fs/link canonicalize for that). The parts a function returns are views of
 * its argument (or the literals "." and "/"); join and normalize allocate
 * from the process heap and return `own str` (free with heap::free[s.data]).
 *
 *   basename["/usr/lib/"]      "lib"        dirname["/usr/lib/"]     "/usr"
 *   file_name["a/b.tar.gz"]    "b.tar.gz"   extension[...]           "gz"
 *   stem[...]                  "b.tar"      parent["a/b"]            "a"
 *   join["a", "b"]             "a/b"        normalize["a//b/./c/.."] "a/b"
 *   fnmatch["*.sig", "x.sig", 0]            true
 */

mode[functional];

use[std::alloc::heap];
use[std::core::bytes];
use[std::core::strings];

// ---- the C library's basename / dirname (musl libgen) -----------------------------------------------------------

// the last component, ignoring trailing slashes: "" is ".", "/" is "/"
func basename[path: str] return[str] {
    if[path.len == 0] {
        return ".";
    };
    mut end = path.len;
    limit[end > 1 && path[end - 1] == 47] {
        set end -= 1;
    };
    if[end == 1 && path[0] == 47] {
        return "/";
    };
    mut start = end;
    limit[start > 0 && path[start - 1] != 47] {
        set start -= 1;
    };
    return path[start until end];
}

// everything but the last component: "" is ".", a path with no slash is ".", "/a" is "/"
func dirname[path: str] return[str] {
    if[path.len == 0] {
        return ".";
    };
    mut end = path.len;
    limit[end > 1 && path[end - 1] == 47] {
        set end -= 1;
    };
    // drop the last component
    limit[end > 0 && path[end - 1] != 47] {
        set end -= 1;
    };
    if[end == 0] {
        return ".";
    };
    // and the slashes before it
    limit[end > 1 && path[end - 1] == 47] {
        set end -= 1;
    };
    return path[0 until end];
}

// ---- Rust's Path accessors ----------------------------------------------------------------------------------------------

func is_absolute[path: str] return[bool] {
    return path.len > 0 && path[0] == 47;
}

func is_relative[path: str] return[bool] {
    return !is_absolute[path];
}

// the final component, or "" for "/" , "" and paths ending in ".."
func file_name[path: str] return[str] {
    expr b = basename[path];
    if[strings::equal[b, "/"] || strings::equal[b, ".."] || b.len == 0] {
        return "";
    };
    if[strings::equal[b, "."] && !strings::ends_with[path, "."]] {
        return "";
    };
    return b;
}

// the part after the last dot of the file name ("" if there is none; a leading dot is part of the name)
func extension[path: str] return[str] {
    expr name = file_name[path];
    expr dot  = strings::rfind_byte[name, 46];
    if[dot <= 0] {
        return "";
    };
    return name[((dot + 1) as u64) until name.len];
}

// the file name without its extension
func stem[path: str] return[str] {
    expr name = file_name[path];
    expr dot  = strings::rfind_byte[name, 46];
    if[dot <= 0] {
        return name;
    };
    return name[0 until (dot as u64)];
}

// the path without its final component; "" for a single relative component, and for "/" and ""
func parent[path: str] return[str] {
    mut end = path.len;
    limit[end > 1 && path[end - 1] == 47] {
        set end -= 1;
    };
    if[end == 0 || (end == 1 && path[0] == 47)] {
        return "";
    };
    limit[end > 0 && path[end - 1] != 47] {
        set end -= 1;
    };
    limit[end > 1 && path[end - 1] == 47] {
        set end -= 1;
    };
    if[end == 1 && path[0] == 47] {
        return "/";
    };
    if[end > 0 && path[end - 1] == 47] {
        return path[0 until (end - 1)];
    };
    return path[0 until end];
}

// does the path end in this extension (no dot)?
func has_extension[path: str, ext: str] return[bool] {
    return strings::equal[extension[path], ext];
}

// ---- components ---------------------------------------------------------------------------------------------------------------

// how many components: "/a//b/" has two ("/" and empty components are not counted)
func component_count[path: str] return[i64] {
    mut n: i64 = 0;
    mut inside = false;
    over[i = 0 until path.len] {
        if[path[i] != 47 && !inside] {
            set n += 1;
        };
        set inside = path[i] != 47;
    };
    return n;
}

// component number i (from 0); "" past the end
func component[path: str, index: i64] return[str] {
    mut n: i64 = 0;
    mut i: u64 = 0;
    limit[i < path.len] {
        limit[i < path.len && path[i] == 47][i += 1] {};
        if[i < path.len] {
            expr start = i;
            limit[i < path.len && path[i] != 47][i += 1] {};
            if[n == index] {
                return path[start until i];
            };
            set n += 1;
        };
    };
    return "";
}

// ---- building paths ---------------------------------------------------------------------------------------------------------------

// a joined with b: b alone if it is absolute (as Rust), else a/b with one slash between
func join[a: str, b: str] return[own str!heap::AllocError] {
    @unsafe {
        if[is_absolute[b] || a.len == 0] {
            return copy_bytes[bitcast[b.data, i64], b.len as i64];
        };
        expr na    = a.len as i64;
        expr nb    = b.len as i64;
        expr slash = a[a.len - 1] != 47;
        mut total  = na + nb;
        if[slash] {
            set total += 1;
        };
        match heap::malloc[total + 1] {
            Ok[p] => {
                expr at = bitcast[p, i64];
                bytes::copy[at, bitcast[a.data, i64], na];
                mut o = na;
                if[slash] {
                    set deref[bitcast[at + o, rawptr], u8] = 47;
                    set o += 1;
                };
                bytes::copy[at + o, bitcast[b.data, i64], nb];
                return Ok[view[bitcast[at, ptr[u8]], total] as str];
            },
            Err[e] => { return Err[heap::AllocError.OutOfMemory]; },
        };
    };
}

// a heap copy of the n bytes at src
private @unsafe func copy_bytes[src: i64, n: i64] return[own str!heap::AllocError] {
    match heap::malloc[n + 1] {
        Ok[p] => {
            bytes::copy[bitcast[p, i64], src, n];
            return Ok[view[bitcast[bitcast[p, i64], ptr[u8]], n] as str];
        },
        Err[e] => { return Err[heap::AllocError.OutOfMemory]; },
    };
}

// the same path with "//" collapsed, "." removed and ".." folded into the component before it
// (lexically: symlinks are not consulted). A relative path may keep leading ".."; the empty result is ".".
func normalize_pop[at: i64, floor_len: i64, len: i64] return[i64] {
    @unsafe {
        mut out: i64 = len;
        limit[out > floor_len && deref[bitcast[at + out - 1, rawptr], u8] != 47][out -= 1] {};
        if[out > floor_len && deref[bitcast[at + out - 1, rawptr], u8] == 47] {
            set out -= 1;
        };
        return out;
    };
}

func normalize_keep_parent[at: i64, len: i64] return[i64] {
    @unsafe {
        mut out: i64 = len;
        if[out > 0] {
            set deref[bitcast[at + out, rawptr], u8] = 47;
            set out += 1;
        };
        set deref[bitcast[at + out, rawptr], u8]     = 46;
        set deref[bitcast[at + out + 1, rawptr], u8] = 46;
        return out + 2;
    };
}

func normalize_keep_component[at: i64, floor_len: i64, len: i64, comp: str] return[i64] {
    @unsafe {
        mut out: i64 = len;
        if[out > floor_len] {
            set deref[bitcast[at + out, rawptr], u8] = 47;
            set out += 1;
        };
        bytes::copy[at + out, bitcast[comp.data, i64], comp.len as i64];
        return out + comp.len as i64;
    };
}

func normalize_component_len[at: i64, floor_len: i64, len: i64, depth: i64, abs: bool, comp: str] return[i64] {
    guard[!strings::equal[comp, "."]] else { return len; };
    guard[strings::equal[comp, ".."]] else {
        return normalize_keep_component[at, floor_len, len, comp];
    };
    if[depth > 0] {
        return normalize_pop[at, floor_len, len];
    };
    if[!abs] {
        return normalize_keep_parent[at, len];
    };
    return len;
}

func normalize_component_depth[depth: i64, comp: str] return[i64] {
    if[strings::equal[comp, "."] || (depth == 0 && strings::equal[comp, ".."])] {
        return depth;
    };
    if[strings::equal[comp, ".."]] { return depth - 1; };
    return depth + 1;
}

func normalize[path: str] return[own str!heap::AllocError] {
    @unsafe {
        expr abs = is_absolute[path];
        match heap::malloc[path.len as i64 + 2] {
            Err[e] => { return Err[heap::AllocError.OutOfMemory]; },
            Ok[p] => {
                expr at      = bitcast[p, i64];
                mut len: i64 = 0;
                if[abs] {
                    set deref[bitcast[at, rawptr], u8] = 47;
                    set len                            = 1;
                };
                expr floor_len = len; // the root: ".." cannot go above it
                mut depth: i64 = 0;   // components kept that ".." may remove
                mut i: u64     = 0;
                limit[i < path.len] {
                    limit[i < path.len && path[i] == 47][i += 1] {};
                    if[i < path.len] {
                        expr start = i;
                        limit[i < path.len && path[i] != 47][i += 1] {};
                        expr comp = path[start until i];
                        set len   = normalize_component_len[at, floor_len, len, depth, abs, comp];
                        set depth = normalize_component_depth[depth, comp];
                    };
                };
                if[len == 0] {
                    set deref[bitcast[at, rawptr], u8] = 46;
                    set len                            = 1;
                };
                return Ok[view[bitcast[at, ptr[u8]], len] as str];
            },
        };
    };
}

// ---- shell patterns (musl's fnmatch) ---------------------------------------------------------------------------------------

const FNM_PATHNAME: i64 = 1;  // a slash matches only a literal slash
const FNM_NOESCAPE: i64 = 2;  // a backslash is an ordinary character
const FNM_PERIOD: i64   = 4;  // a leading period must be matched by a literal period
const FNM_CASEFOLD: i64 = 16; // ignore ASCII case

func fold[c: u8, flags: i64] return[u8] {
    if[(flags & FNM_CASEFOLD) != 0] {
        return strings::to_lower[c];
    };
    return c;
}

// does byte c belong to the POSIX class named by the bytes name[0 until n]?
func in_class[name: str, c: u8] return[bool] {
    if[strings::equal[name, "alpha"]] { return strings::is_alpha[c]; };
    if[strings::equal[name, "digit"]] { return strings::is_digit[c]; };
    if[strings::equal[name, "alnum"]] { return strings::is_alnum[c]; };
    if[strings::equal[name, "upper"]] { return strings::is_upper[c]; };
    if[strings::equal[name, "lower"]] { return strings::is_lower[c]; };
    if[strings::equal[name, "space"]] { return strings::is_space[c]; };
    if[strings::equal[name, "blank"]] { return c == 32 || c == 9; };
    if[strings::equal[name, "punct"]] { return c > 32 && c < 127 && !strings::is_alnum[c]; };
    if[strings::equal[name, "xdigit"]] { return strings::is_digit[c] || (c >= 97 && c <= 102) || (c >= 65 && c <= 70); };
    if[strings::equal[name, "print"]] { return c >= 32 && c < 127; };
    if[strings::equal[name, "graph"]] { return c > 32 && c < 127; };
    if[strings::equal[name, "cntrl"]] { return c < 32 || c == 127; };
    return false;
}

// A bracket expression whose first byte after the '[' is pat[p0]: -1 when it is
// not closed (then '[' is an ordinary byte), else (index just past ']') << 1 | matched.
func bracket[pat: str, p0: u64, c: u8, flags: i64] return[i64] {
    mut p      = p0;
    mut negate = false;
    if[p < pat.len && (pat[p] == 33 || pat[p] == 94)] {
        set negate = true;
        set p += 1;
    };
    mut matched = false;
    mut first   = true;
    limit {
        if[p >= pat.len] {
            return 0 - 1;
        };
        if[pat[p] == 93 && !first] {
            set p += 1;
            break;
        };
        set first = false;
        if[pat[p] == 91 && p + 1 < pat.len && pat[p + 1] == 58] {
            // [:class:]
            mut q = p + 2;
            limit[q + 1 < pat.len && !(pat[q] == 58 && pat[q + 1] == 93)][q += 1] {};
            if[q + 1 >= pat.len] {
                return 0 - 1;
            };
            if[in_class[pat[(p + 2) until q], c]] {
                set matched = true;
            };
            set p = q + 2;
        } else {
            mut lo = pat[p];
            if[pat[p] == 92 && (flags & FNM_NOESCAPE) == 0 && p + 1 < pat.len] {
                set p += 1;
                set lo = pat[p];
            };
            set p += 1;
            if[p + 1 < pat.len && pat[p] == 45 && pat[p + 1] != 93] {
                mut hi = pat[p + 1];
                set p += 2;
                if[hi == 92 && (flags & FNM_NOESCAPE) == 0 && p < pat.len] {
                    set hi = pat[p];
                    set p += 1;
                };
                if[fold[c, flags] >= fold[lo, flags] && fold[c, flags] <= fold[hi, flags]] {
                    set matched = true;
                };
            } else {
                if[fold[c, flags] == fold[lo, flags]] {
                    set matched = true;
                };
            };
        };
    };
    expr hit = matched != negate;
    if[hit] {
        return ((p as i64) << 1) | 1;
    };
    return (p as i64) << 1;
}

// does the string match the shell pattern? ('*', '?', '[a-z]', '[!x]', '[[:digit:]]', backslash escapes)
func fnmatch[pat: str, s: str, flags: i64] return[bool] {
    mut p: u64      = 0;
    mut i: u64      = 0;
    mut star_p: i64 = 0 - 1; // the pattern position after the last '*' (to backtrack to)
    mut star_i: u64 = 0;     // where that '*' has consumed up to
    limit {
        mut act: i64 = 2; // 0 matched an item, 1 met a '*', 2 mismatch
        mut dp: u64  = 1; // pattern bytes the matched item used
        if[p < pat.len] {
            expr pc = pat[p];
            // FNM_PERIOD: a period at the start (or after a '/' with FNM_PATHNAME) must be matched literally
            expr at_start = i < s.len && s[i] == 46 && (flags & FNM_PERIOD) != 0
                && (i == 0 || ((flags & FNM_PATHNAME) != 0 && s[i - 1] == 47));
            if[pc == 42] {
                if[!at_start] {
                    set act = 1;
                };
            } elif[i < s.len] {
                expr sc      = s[i];
                expr blocked = at_start || ((flags & FNM_PATHNAME) != 0 && sc == 47);
                if[pc == 63] {
                    if[!blocked] {
                        set act = 0;
                    };
                } elif[pc == 91] {
                    expr r = bracket[pat, p + 1, sc, flags];
                    if[r < 0] {
                        if[fold[sc, flags] == 91] {
                            set act = 0;
                        };
                    } elif[(r & 1) == 1 && !blocked] {
                        set act = 0;
                        set dp  = ((r >> 1) as u64) - p;
                    };
                } else {
                    mut lit       = pc;
                    mut used: u64 = 1;
                    if[pc == 92 && (flags & FNM_NOESCAPE) == 0 && p + 1 < pat.len] {
                        set lit  = pat[p + 1];
                        set used = 2;
                    };
                    if[fold[sc, flags] == fold[lit, flags]] {
                        set act = 0;
                        set dp  = used;
                    };
                };
            };
        } elif[i == s.len] {
            return true;
        };
        if[act == 0] {
            set p += dp;
            set i += 1;
        } elif[act == 1] {
            set star_p = (p + 1) as i64;
            set star_i = i;
            set p += 1;
        } else {
            // mismatch: let the last '*' swallow one more byte, unless that crosses a '/' it may not
            if[star_p < 0 || star_i >= s.len || ((flags & FNM_PATHNAME) != 0 && s[star_i] == 47)] {
                return false;
            };
            set star_i += 1;
            set i = star_i;
            set p = star_p as u64;
        };
    };
    return false;
}
