/*
 * std/script — what a tool script needs in one `use` (docs/internals/sigscript-syntax.md
 * §2.4, §2.8). An ordinary library module: no prelude, nothing implicit, and
 * Sigma programs may use it too.
 *
 *   use[std::script];
 *   expr n = script::arg_count[];               // arguments after the program name
 *   expr first = script::arg[0];                // "" when out of range
 *   script::run[["sigc", src, "-o", out]]?;      // exit 0, else Err[ProcError.Failed]
 *   expr code = script::status[["git", "diff", "--quiet"]]?;   // the exit code
 *   expr head = script::output[["git", "rev-parse", "HEAD"]]?; // stdout
 *   expr home = script::env["HOME"];            // "" when unset
 *   expr tmp = script::temp_dir["build-"]?;     // a fresh directory under $TMPDIR or /tmp
 *   script::remove_tree[tmp[..]]?;              // rm -rf
 *   expr p = script::join[dir, "out.txt"]?;     // basename / dirname / extension too
 *
 *   mut d = script::document[];            // JSON / TOML into std::encoding's tree
 *   expr root = script::load_toml[d, "SIGMA.toml"]?;
 *   io::print[d.text_of[d.path[root, "package.name"]], "\n"];
 *
 * Lists are text, one item per line, as a shell has them: glob, list_dir
 * and sort_lines return them, and line_end walks them (and any file):
 *
 *   expr files = script::glob["tests/case_*.sig"]?; // sorted paths
 *   expr srcs  = script::files["*.sig"]?;   // recursive, honouring .gitignore
 *   mut at = 0;
 *   limit[at < files.len] {
 *       expr e = script::line_end[files[..], at];
 *       expr f = files[at until e] as str;      // one path
 *       set at = e + 1;
 *   };
 *
 * Commands run without a shell: each element is one argument, the program is
 * found on PATH, and each run echoes "[CMD] ..." to stderr (cmd::set_echo).
 * A script that imports std::script needs the fs, proc and env capabilities
 * (caps[...]); a narrower script imports the modules it needs instead.
 */

mode[functional];

export use[ProcError, set_echo from std::process::cmd];
export use[basename, dirname, extension, join, stem from std::fs::path];

use[std::process::cmd];
use[std::process::args];
use[std::process::env as penv];
use[std::fs::file];
use[std::fs::dir];
use[std::fs::link];
use[std::fs::error];
use[std::alloc::heap];
use[std::encoding::document as doc];
use[std::encoding::json];
use[std::encoding::toml];
use[std::fs::stat];
use[std::fs::path as fpath];
use[std::fs::ignore];
use[std::core::strings];
use[std::collections::text];
use[std::collections::vector];
use[std::collections::stringmap];
use[std::time::clock];
use[std::comp::zlib];
use[std::comp::gzip];
use[std::comp::error as comp_error];

// the number of arguments after the program name
func arg_count[] return[i64] {
    expr n = args::count[];
    if[n < 1] {
        return 0;
    };
    return n - 1;
}

// argument i after the program name (0 is the first); "" when out of range
func arg[i: i64] return[str] {
    if[i < 0] {
        return "";
    };
    return args::get[i + 1];
}

// the script as it was invoked
func program[] return[str] {
    return args::program[];
}

// the environment variable name, or "" when it is unset
func env[name: str] return[str] {
    return penv::get[name];
}

// run argv and wait; Ok[0] on exit 0, else Err (Failed, NotFound, ...)
func run[argv: noescape slice[str]] return[i64!ProcError] {
    mut c = cmd::new[];
    c.args_from[argv];
    return c.run[];
}

// run argv and wait; its exit code (nonzero is not an error)
func status[argv: noescape slice[str]] return[i64!ProcError] {
    mut c = cmd::new[];
    c.args_from[argv];
    return c.status[];
}

// run argv and wait; its standard output
func output[argv: noescape slice[str]] return[own str!ProcError] {
    mut c = cmd::new[];
    c.args_from[argv];
    return c.output[];
}

// a new directory named prefix and six random characters, under $TMPDIR (or
// /tmp); its path, owned by the caller. Remove it with remove_tree.
func temp_dir[prefix: str] return[own str!error::IOError] {
    expr t = penv::get["TMPDIR"];
    if[t.len == 0] {
        return link::temp_dir["/tmp", prefix];
    };
    return link::temp_dir[t, prefix];
}

// remove path and everything under it (rm -rf); Ok when it was not there
func remove_tree[path: str] return[i64!error::IOError] {
    return dir::remove_dir_all[path];
}

// an empty std::encoding document on the heap (d.deinit[] frees it)
func document[] return[doc::document] {
    return doc::document_new[heap::default_allocator[]];
}

// read the JSON file at path into d: its root node
func load_json[d: inout doc::document, path: str] return[i64!_] {
    expr text = file::load[path]?;
    return Ok[json::parse[d, text[..]]?];
}

// parse the JSON text into d: its root node
func load_json_text[d: inout doc::document, text: str] return[i64!_] {
    return Ok[json::parse[d, text]?];
}

// read the TOML file at path into d: its root table
func load_toml[d: inout doc::document, path: str] return[i64!_] {
    expr text = file::load[path]?;
    return Ok[toml::parse[d, text[..], heap::default_allocator[]]?];
}

// ---- text and lists ---------------------------------------------------

// the file's contents (owned)
func read[path: str] return[own str!error::IOError] {
    return file::load[path];
}

// replace the file's contents with s
func write[path: str, s: str] return[i64!error::IOError] {
    return file::save[path, s];
}

// does path name anything (a file, a directory, ...)?
func exists[path: str] return[bool] {
    return stat::exists[path];
}

func is_dir[path: str] return[bool] {
    return stat::is_dir[path];
}

// the end of the line that starts at `at` in s: the index of its newline,
// or strings::len[s] for the last line
func line_end[s: str, at: i64] return[i64] {
    mut e = at;
    limit[e < strings::len[s] && s[e] != 10][e += 1] {};
    return e;
}

// s with every occurrence of from replaced by to (from must not be "")
func replace[s: str, from: str, to: str] return[own str!heap::AllocError] {
    mut b  = text::builder_new[heap::default_allocator[]];
    mut at = 0;
    limit[at <= strings::len[s]] {
        expr rest = s[at until strings::len[s]] as str;
        expr k    = strings::find[rest, from];
        if[k < 0 || strings::len[from] == 0] {
            b.append[rest]?;
            break;
        };
        b.append[rest[0 until k] as str]?;
        b.append[to]?;
        set at += k + strings::len[from];
    };
    return b.to_owned[];
}

// the lines of s in byte order, each ending in a newline
func sort_lines[s: str] return[own str!heap::AllocError] {
    mut starts = vector::vector_new[i64][heap::default_allocator[]];
    mut ends   = vector::vector_new[i64][heap::default_allocator[]];
    mut at     = 0;
    limit[at < strings::len[s]] {
        expr e = line_end[s, at];
        starts.push[at];
        ends.push[e];
        set at = e + 1;
    };
    expr n = starts.count[];
    // shell sort on the line indices
    mut ix = vector::vector_new[i64][heap::default_allocator[]];
    over[i = 0 until n] {
        ix.push[i];
    };
    mut gap = n / 2;
    limit[gap > 0][gap /= 2] {
        over[i = gap until n] {
            expr t  = ix.get[i];
            expr tl = s[starts.get[t] until ends.get[t]] as str;
            mut j   = i;
            limit[j >= gap] {
                expr u = ix.get[j - gap];
                if[strings::compare[s[starts.get[u] until ends.get[u]] as str, tl] <= 0] {
                    break;
                };
                ix.put[j, u];
                set j -= gap;
            };
            ix.put[j, t];
        };
    };
    mut b = text::builder_new[heap::default_allocator[]];
    over[i = 0 until n] {
        expr t = ix.get[i];
        b.append[s[starts.get[t] until ends.get[t]] as str]?;
        b.append["\n"]?;
    };
    starts.deinit[];
    ends.deinit[];
    ix.deinit[];
    return b.to_owned[];
}

// the entry names of a directory, sorted, one per line
func list_dir[path: str] return[own str!_] {
    expr names = dir::list[path]?;
    return Ok[sort_lines[names[..]]?];
}

func has_wild[s: str] return[bool] {
    over[i = 0 until strings::len[s]] {
        if[s[i] == 42 || s[i] == 63 || s[i] == 91] {
            return true;
        };
    };
    return false;
}

// the paths matching pattern, sorted, one per line. Any component may hold
// wildcards (*, ?, [...]): "tests/*.sig", "tests/*/*.sig", "*.py". "" when
// nothing matches (or the directory is gone)
func glob[pattern: str] return[own str!_] {
    expr slash   = strings::rfind_byte[pattern, 47];
    mut d: str   = ".";
    mut pat: str = pattern;
    if[slash >= 0] {
        set d   = pattern[0 until slash] as str;
        set pat = pattern[slash + 1 until strings::len[pattern]] as str;
        if[slash == 0] {
            set d = "/";
        };
    };
    // a wildcard directory: each directory it matches, in turn
    if[slash > 0 && has_wild[d]] {
        expr dirs = glob[d]?;
        expr ds   = dirs[..];
        mut b     = text::builder_new[heap::default_allocator[]];
        mut at    = 0;
        limit[at < strings::len[ds]] {
            expr e  = line_end[ds, at];
            expr dn = ds[at until e] as str;
            set at  = e + 1;
            if[!stat::is_dir[dn]] {
                continue;
            };
            expr sub = text::join[[dn, "/", pat], ""]?;
            expr got = glob[sub[..]]?;
            b.append[got[..]]?;
        };
        return Ok[b.to_owned[]?];
    };
    if[!stat::is_dir[d]] {
        return Ok[text::concat["", ""]?];
    };
    expr names = list_dir[d]?;
    expr ns    = names[..];
    mut b      = text::builder_new[heap::default_allocator[]];
    mut at     = 0;
    limit[at < strings::len[ns]] {
        expr e    = line_end[ns, at];
        expr name = ns[at until e] as str;
        set at    = e + 1;
        if[fpath::fnmatch[pat, name, 4]] {
            if[slash >= 0] {
                b.append[pattern[0 until slash + 1] as str]?;
            };
            b.append[name]?;
            b.append["\n"]?;
        };
    };
    return Ok[b.to_owned[]?];
}

// the files under the current directory that git would not ignore and that
// match pattern, gitignore syntax ("*.sig" at any depth, "src/**/*.c", ""
// for all), sorted, one relative path per line. Reads every .gitignore on
// the way and .git/info/exclude; .git itself is left out (std::fs::ignore)
func files[pattern: str] return[own str!_] {
    expr raw = ignore::glob[".", pattern, ignore::DEFAULT]?;
    expr s   = sort_lines[raw[..]]?;
    text::free[raw];
    return Ok[s];
}

// every file under dir (recursively; directories themselves left out),
// sorted, one path per line, each beginning with dir + "/"
func walk[root: str] return[own str!_] {
    mut b = text::builder_new[heap::default_allocator[]];
    walk_into[b, root]?;
    expr all = b.to_owned[]?;
    return Ok[sort_lines[all[..]]?];
}

func walk_into[b: inout text::builder, d: str] return[i64!_] {
    expr names = dir::list[d]?;
    expr ns    = names[..];
    mut at     = 0;
    limit[at < strings::len[ns]] {
        expr e    = line_end[ns, at];
        expr name = ns[at until e] as str;
        set at    = e + 1;
        expr p    = fpath::join[d, name]?;
        if[stat::is_dir[p[..]]] {
            walk_into[b, p[..]]?;
        } else {
            b.append[p[..]]?;
            b.append["\n"]?;
        };
    };
    return Ok[0];
}

// ---- table: str -> str --------------------------------------------------

/*
 * a map from str to str for scripts. put copies the key and the value into
 * memory the table owns; get / key_at / value_at return views of those
 * copies, valid until t.deinit[]. Keys keep the order they were first put
 * in, so a script can walk them deterministically:
 *
 *   mut t = script::table_new[];
 *   t.put["sys_read", "func sys_read[fd: i64] ..."]?;
 *   over[i = 0 until t.count[]] { io::print[t.key_at[i], " = ", t.value_at[i], "\n"]; };
 */
store table {
    mut index: stringmap::stringmap;
    mut kp:    vector::vector[i64];
    mut kn:    vector::vector[i64];
    mut vp:    vector::vector[i64];
    mut vn:    vector::vector[i64];

    // set k to v (a new key goes last; an existing one keeps its place)
    op put[self: table, k: str, v: str] return[i64!heap::AllocError] {
        @unsafe {
            expr vc = text::concat[v, ""]?;
            expr i  = self.index.get_or[k, 0 - 1];
            if[i >= 0] {
                self.vp.put[i, bitcast[vc.data, i64]];
                self.vn.put[i, strings::len[v]];
                return Ok[i];
            };
            expr kc = text::concat[k, ""]?;
            expr n  = self.kp.count[];
            self.kp.push[bitcast[kc.data, i64]];
            self.kn.push[strings::len[k]];
            self.vp.push[bitcast[vc.data, i64]];
            self.vn.push[strings::len[v]];
            self.index.put[k, n];
            return Ok[n];
        };
    }

    op has[self: table, k: str] return[bool] {
        return self.index.has[k];
    }

    // k's value, or "" when it has none
    op get[self: table, k: str] return[str] {
        expr i = self.index.get_or[k, 0 - 1];
        if[i < 0] {
            return "";
        };
        return self.value_at[i];
    }

    op count[self: table] return[i64] {
        return self.kp.count[];
    }

    op key_at[self: table, i: i64] return[str] {
        @unsafe {
            return view[bitcast[self.kp.get[i], ptr[u8]], self.kn.get[i]] as str;
        };
    }

    op value_at[self: table, i: i64] return[str] {
        @unsafe {
            return view[bitcast[self.vp.get[i], ptr[u8]], self.vn.get[i]] as str;
        };
    }

    op deinit[self: table] {
        self.kp.deinit[];
        self.kn.deinit[];
        self.vp.deinit[];
        self.vn.deinit[];
    }
}

func table_new[] return[table] {
    expr a = heap::default_allocator[];
    return table[
        index = stringmap::stringmap[slots = 0, len = 0, cap = 0],
        kp = vector::vector_new[i64][a],
        kn = vector::vector_new[i64][a],
        vp = vector::vector_new[i64][a],
        vn = vector::vector_new[i64][a],
    ];
}

// ---- commands from text -------------------------------------------------

// a command whose argv is text, one argument per line (empty lines skipped):
// for argument lists a script builds (module lists, test names)
func cmd_of_lines[argv: str] return[cmd::Cmd] {
    mut c  = cmd::new[];
    mut at = 0;
    limit[at < strings::len[argv]] {
        expr e = line_end[argv, at];
        if[e > at] {
            c.arg[argv[at until e] as str];
        };
        set at = e + 1;
    };
    return c;
}

// run / status / output with the argv as lines
func run_lines[argv: str] return[i64!ProcError] {
    mut c = cmd_of_lines[argv];
    return c.run[];
}

func status_lines[argv: str] return[i64!ProcError] {
    mut c = cmd_of_lines[argv];
    return c.status[];
}

func output_lines[argv: str] return[own str!ProcError] {
    mut c = cmd_of_lines[argv];
    return c.output[];
}

// run argv and wait; its standard output and standard error together, as a
// terminal would show them (2>&1), whatever its exit code
func output_all[argv: noescape slice[str]] return[own str!ProcError] {
    mut c = cmd::new[];
    c.args_from[argv];
    c.stderr_to_stdout[];
    return c.output_any[];
}

// ---- whitespace fields (Python's str.split()) -------------------------------

// the number of whitespace-separated fields of s
func ws_count[s: str] return[i64] {
    mut n    = 0;
    mut at   = 0;
    expr len = strings::len[s];
    limit[at < len] {
        limit[at < len && strings::is_space[s[at]]][at += 1] {};
        if[at >= len] {
            break;
        };
        set n += 1;
        limit[at < len && !strings::is_space[s[at]]][at += 1] {};
    };
    return n;
}

// the start of field i, or the length of s when there is none
func ws_start[s: str, i: i64] return[i64] {
    mut k    = 0;
    mut at   = 0;
    expr len = strings::len[s];
    limit[at < len] {
        limit[at < len && strings::is_space[s[at]]][at += 1] {};
        if[at >= len] {
            break;
        };
        if[k == i] {
            return at;
        };
        set k += 1;
        limit[at < len && !strings::is_space[s[at]]][at += 1] {};
    };
    return len;
}

// field i of s ("" when s has fewer)
func ws_field[s: str, i: i64] return[str] {
    expr a = ws_start[s, i];
    mut e  = a;
    limit[e < strings::len[s] && !strings::is_space[s[e]]][e += 1] {};
    return s[a until e] as str;
}

// s from field i on, as str.split(None, i)'s last element ("" when fewer)
func ws_rest[s: str, i: i64] return[str] {
    return s[ws_start[s, i] until strings::len[s]] as str;
}

// ---- padding (printf's %0Nd, %-Ns, %Ns) -------------------------------------

// v in decimal, zero-padded to width digits (after a minus sign)
func pad_num[v: i64, width: i64] return[own str!heap::AllocError] {
    mut digits: array[u8, 24];
    mut n = 0;
    mut x = v;
    if[x < 0] {
        set x = 0 - x;
    };
    limit[x > 0 || n == 0][n += 1] {
        set digits[n] = (48 + (x % 10)) as u8;
        set x         = x / 10;
    };
    mut b = text::builder_new[heap::default_allocator[]];
    if[v < 0] {
        b.append["-"]?;
    };
    over[k = n until width] {
        b.append["0"]?;
    };
    mut i = n - 1;
    limit[i >= 0][i -= 1] {
        b.append[["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"][(digits[i] as i64) - 48]]?;
    };
    return b.to_owned[];
}

// s with spaces after it up to width bytes (%-Ns)
func pad_right[s: str, width: i64] return[own str!heap::AllocError] {
    mut b = text::builder_new[heap::default_allocator[]];
    b.append[s]?;
    over[k = strings::len[s] until width] {
        b.append[" "]?;
    };
    return b.to_owned[];
}

// s with spaces before it up to width bytes (%Ns)
func pad_left[s: str, width: i64] return[own str!heap::AllocError] {
    mut b = text::builder_new[heap::default_allocator[]];
    over[k = strings::len[s] until width] {
        b.append[" "]?;
    };
    b.append[s]?;
    return b.to_owned[];
}

// ---- children in the background -------------------------------------------

// start argv without waiting: its pid (wait with poll, or script::wait)
func spawn[argv: noescape slice[str]] return[i64!ProcError] {
    mut c = cmd::new[];
    c.args_from[argv];
    return c.spawn[];
}

// start argv as the leader of a new process group (kill[-pid, ...] then
// reaches everything it starts)
func spawn_group[argv: noescape slice[str]] return[i64!ProcError] {
    mut c = cmd::new[];
    c.args_from[argv];
    c.new_session[];
    return c.spawn[];
}

// has child pid ended? Its exit code when it has, -2 while it runs
func poll[pid: i64] return[i64!ProcError] {
    return cmd::try_wait[pid];
}

// wait for child pid to end; its exit code
func wait[pid: i64] return[i64!ProcError] {
    return cmd::wait_code[pid];
}

// send a signal (15 TERM, 9 KILL, 2 INT) to pid, or to process group -pid
func kill[pid: i64, sig: i64] return[i64] {
    return cmd::signal[pid, sig];
}

// pause for ms milliseconds
func sleep_ms[ms: i64] {
    clock::sleep[ms];
}

// milliseconds on a monotonic clock (for measuring durations)
func millis[] return[i64] {
    return clock::nanos[] / 1000000;
}

// the path a command name runs from: itself when it has a '/', else the
// first PATH entry holding it; "" when there is none
func which[name: str] return[own str!_] {
    if[strings::find_byte[name, 47] >= 0] {
        if[stat::exists[name]] {
            return Ok[text::concat[name, ""]?];
        };
        return Ok[text::concat["", ""]?];
    };
    expr path = penv::get["PATH"];
    mut at    = 0;
    limit[at <= strings::len[path]] {
        mut e = at;
        limit[e < strings::len[path] && path[e] != 58][e += 1] {};
        mut d: str = path[at until e] as str;
        if[strings::len[d] == 0] {
            set d = ".";
        };
        expr p = fpath::join[d, name]?;
        if[stat::is_file[p[..]]] {
            return Ok[p];
        };
        set at = e + 1;
    };
    return Ok[text::concat["", ""]?];
}

// ---- JSON values --------------------------------------------------------------

// are the JSON texts a and b the same value, as Python compares parsed JSON
// (objects ignore key order, 1 == 1.0)? false when either does not parse
func json_equal[a: str, b: str] return[bool] {
    mut d       = document[];
    mut ra: i64 = 0 - 1;
    mut rb: i64 = 0 - 1;
    match json::parse[d, a] {
        Ok[r] => { set ra = r; },
        Err[e] => {
            d.deinit[];
            return false;
        },
    };
    match json::parse[d, b] {
        Ok[r] => { set rb = r; },
        Err[e] => {
            d.deinit[];
            return false;
        },
    };
    expr same = node_equal[d, ra, rb];
    d.deinit[];
    return same;
}

func node_equal[d: doc::document, x: i64, y: i64] return[bool] {
    expr kx = d.kind[x];
    expr ky = d.kind[y];
    // numbers: an integer equals a float of the same value
    if[(kx == 2 || kx == 3) && (ky == 2 || ky == 3)] {
        if[kx == 2 && ky == 2] {
            return d.as_int[x] == d.as_int[y];
        };
        return d.as_float[x] == d.as_float[y];
    };
    if[kx != ky] {
        return false;
    };
    if[kx == 0] {
        return true;
    };
    if[kx == 1] {
        return d.as_bool[x] == d.as_bool[y];
    };
    if[kx == 4] {
        return strings::equal[d.text_of[x], d.text_of[y]];
    };
    if[kx == 5] {
        if[d.len[x] != d.len[y]] {
            return false;
        };
        mut cx = d.first[x];
        mut cy = d.first[y];
        limit[cx >= 0] {
            if[!node_equal[d, cx, cy]] {
                return false;
            };
            set cx = d.next[cx];
            set cy = d.next[cy];
        };
        return true;
    };
    // objects, as Python's dicts: a repeated key keeps its last value; the
    // same keys, each with an equal value
    if[distinct_keys[d, x] != distinct_keys[d, y]] {
        return false;
    };
    mut cx = d.first[x];
    limit[cx >= 0] {
        expr k = d.key_of[cx];
        if[last_with_key[d, x, k] == cx] {
            expr cy = last_with_key[d, y, k];
            if[cy < 0 || !node_equal[d, cx, cy]] {
                return false;
            };
        };
        set cx = d.next[cx];
    };
    return true;
}

// the last child of object n with key k, or -1
func last_with_key[d: doc::document, n: i64, k: str] return[i64] {
    mut found = 0 - 1;
    mut c     = d.first[n];
    limit[c >= 0] {
        if[strings::equal[d.key_of[c], k]] {
            set found = c;
        };
        set c = d.next[c];
    };
    return found;
}

// how many different keys object n has
func distinct_keys[d: doc::document, n: i64] return[i64] {
    mut count = 0;
    mut c     = d.first[n];
    limit[c >= 0] {
        if[last_with_key[d, n, d.key_of[c]] == c] {
            set count += 1;
        };
        set c = d.next[c];
    };
    return count;
}

// the JSON values of a text holding several in a row (a JSON stream), as one
// JSON array's text: "1 {\"a\": 2}" -> "[1,{\"a\": 2}]"
func json_split[t: str] return[own str!heap::AllocError] {
    mut b     = text::builder_new[heap::default_allocator[]];
    mut i     = 0;
    mut first = true;
    expr n    = strings::len[t];
    b.append["["]?;
    limit[i < n] {
        limit[i < n && strings::is_space[t[i]]][i += 1] {};
        if[i >= n] {
            break;
        };
        expr start = i;
        mut depth  = 0;
        limit[i < n] {
            expr c = t[i];
            if[c == 34] {
                set i += 1;
                limit[i < n && t[i] != 34][i += 1] {
                    if[t[i] == 92] {
                        set i += 1;
                    };
                };
                set i += 1;
            } elif[c == 91 || c == 123] {
                set depth += 1;
                set i += 1;
            } elif[c == 93 || c == 125] {
                set depth -= 1;
                set i += 1;
            } elif[depth == 0 && strings::is_space[c]] {
                break;
            } else {
                set i += 1;
            };
            if[depth == 0 && (c == 93 || c == 125 || c == 34)] {
                break;
            };
        };
        if[!first] {
            b.append[","]?;
        };
        set first = false;
        b.append[t[start until i] as str]?;
    };
    b.append["]"]?;
    return b.to_owned[];
}

// ---- compressed data --------------------------------------------------------

// s inflated as a zlib stream (RFC 1950, PNG IDAT, Tiled "zlib"), owned
func zlib_decompress[s: str] return[own str!comp_error::CompError] {
    return inflate_owned[s, 0];
}

// s inflated as a gzip member (RFC 1952, Tiled "gzip"), owned
func gzip_decompress[s: str] return[own str!comp_error::CompError] {
    return inflate_owned[s, 1];
}

// one-shot decoders want the whole output up front: grow a heap buffer
// until it holds it
private func inflate_owned[s: str, format: i64] return[own str!comp_error::CompError] {
    @unsafe {
        mut cap: i64 = (s.len as i64) * 4 + 256;
        limit {
            expr at = match heap::malloc[cap + 1] {
                Ok[p] => bitcast[p, i64],
                Err[e] => 0,
            };
            if[at == 0] {
                return Err[comp_error::CompError.OutputTooSmall];
            };
            mut dst                          = view[bitcast[at, ptr[u8]], cap] as mut slice[u8];
            mut r: i64!comp_error::CompError = Ok[0];
            if[format == 0] {
                set r = zlib::decompress[s as slice[u8], dst];
            } else {
                set r = gzip::decompress[s as slice[u8], dst];
            };
            match r {
                Ok[n] => {
                    return Ok[view[bitcast[at, ptr[u8]], n] as str];
                },
                Err[e] => {
                    heap::free[bitcast[at, voidptr]];
                    if[e != comp_error::CompError.OutputTooSmall || cap > (1 << 30)] {
                        return Err[e];
                    };
                    set cap = cap * 4;
                },
            };
        };
    };
    return Err[comp_error::CompError.OutputTooSmall];
}
