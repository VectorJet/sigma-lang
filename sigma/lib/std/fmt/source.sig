/*
 * std/fmt/source — the source formatter (book 27.12): which files, --check,
 * -l, --diff, in place. `sigc fmt` only runs a program: ./fmt.sig when the
 * project has one, else the toolchain's std/fmt/driver.sig, whose main calls
 * run[] (the arguments as given).
 *
 *   [paths...]                 the files to format; a directory means every
 *                              .sig and .sigs file under it, minus generated
 *                              files and dot, build, bootstrap, frozen
 *                              and third_party directories
 *   --check                    name each file that is not formatted; exit 1
 *   -l                         name each file that is not formatted
 *   --diff                     print what would change, as a unified diff
 *   --stdin (or -)             format standard input to standard output;
 *                              with --check, exit 1 when it is not formatted
 *   -j N                       files at once (default: the CPUs)
 *   --sigc PATH                the compiler (sigc fmt passes itself)
 *
 * The layout is here, in print.sig and align.sig, over std::syntax's tokens:
 * the frontend runs once per process, so each file is formatted by a worker
 * (`RUNNER --fmt-one SIGC FILE OUT`), and a result is written only after it
 * has been checked (it parses; the same tokens, commas aside; the same
 * comments). This module walks, decides what to compare, prints the report
 * and replaces a file by renaming a finished copy over it. Symbolic links are
 * not followed.
 *
 * The ignore list leaves paths out of a directory walk and out of a named
 * path. It comes from the rules files SIGMA.toml's [fmt] rules names (else
 * fmt.rules beside it), then [fmt.config] ignore: strings relative to the
 * SIGMA.toml's directory, an exact path, or a
 * directory and everything below it when it ends with a slash and two stars.
 * A pattern that escapes the project root is an error, as is an ignore that is
 * not an array of strings. Nested SIGMA.toml files are not read: the nearest
 * one above each path on the command line governs that whole path.
 */

use[std::io];
use[std::core::strings];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::collections::text];
use[std::alloc::heap];
use[std::fs::file];
use[std::fs::path];
use[std::fs::dir];
use[std::fs::stat];
use[std::fs::link];
use[std::build::walk];
use[std::syntax];
use[align from std::fmt::source::align];
use[comment_digest, print, token_digest from std::fmt::source::print];
use[std::process::args];
use[std::process::cmd];
use[std::process::proc];
use[std::platform::syscall::calls];
use[std::process::progress];
use[std::time];
use[std::text::diff];
use[std::encoding::toml];
use[std::encoding::document as doc];
use[std::crypto::hash];
use[std::crypto::encoding as hexenc];

const USAGE: str = "usage: sigc fmt [--check | -l | --diff] [-j N] [--sigc PATH] [paths...]\n       sigc fmt [--check | -l | --diff] --stdin (or -, or no paths)\n";

const FMT_WRITE: i64 = 0;
const FMT_CHECK: i64 = 1;
const FMT_LIST: i64  = 2;
const FMT_DIFF: i64  = 3;

const TMP_EXT: str = ".fmt~";

// ---- strings and lists ---------------------------------------------------------

// the concatenation, on the heap (it lives until the program ends)
func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["fmt: out of memory"]; },
    };
    return "";
}

func push[v: vector[str], s: str] {
    match v.push[s] {
        Ok[n] => {},
        Err[e] => { panic["fmt: out of memory"]; },
    };
}

func new_list[] return[vector[str]] {
    return vector_new[str][heap::default_allocator[]];
}

func report[s: str] {
    io::eprint[[s]];
}

func drop_tmp[p: str] {
    match dir::remove_file[p] {
        Ok[x] => {},
        Err[e] => {},
    };
}

// ---- paths ---------------------------------------------------------------------

// p made absolute and normalized (a fresh string)
func abs_of[p: str] return[str] {
    mut full = p;
    if[!path::is_absolute[p]] {
        match dir::current_dir[] {
            Ok[c] => { set full = cat[[c[..], "/", p]]; },
            Err[e] => {},
        };
    };
    match path::normalize[full] {
        Ok[n] => { return cat[[n[..]]]; },
        Err[e] => { return cat[[full]]; },
    };
}

// the SIGMA.toml in dir or a directory above it, or ""
func toml_up[dir: str] return[str] {
    mut d = dir;
    limit {
        expr t = cat[[d, "/SIGMA.toml"]];
        if[stat::is_file[t]] {
            return t;
        };
        expr up = path::dirname[d];
        if[strings::equal[up, d] || up.len == 0] {
            return "";
        };
        set d = up;
    };
    return "";
}

// ---- [fmt.config] in SIGMA.toml -------------------------------------------------

store Settings {
    mut root: str;         // the SIGMA.toml's directory, absolute; "" = none found
    pats:     vector[str]; // absolute paths; a trailing /** is a directory prefix
}

mut G_bad: bool = false; // an invalid [fmt.config] was reported

func empty_settings[] return[Settings] {
    return Settings[root = "", pats = new_list[]];
}

func config_error[what: str] {
    report[cat[["sigc fmt: invalid fmt.config.ignore in SIGMA.toml: ", what, "\n"]]];
    set G_bad = true;
}

// one ignore entry: absolute, and kept inside the project root
func config_pattern[root: str, s: str, out: vector[str]] {
    expr prefix = strings::ends_with[s, "/**"];
    mut rel     = s;
    if[prefix] {
        expr n  = s.len as i64;
        set rel = s[0 until n - 3];
    };
    expr full = abs_of[cat[[root, "/", rel]]];
    if[!strings::starts_with[full, cat[[root, "/"]]]] {
        config_error["ignored paths must stay inside the project root"];
        return;
    };
    if[prefix] {
        push[out, cat[[full, "/**"]]];
    } else {
        push[out, full];
    };
}

// the members of an ignore array, each a string
func config_ignore[d: doc::document, node: i64, root: str, pats: vector[str]] {
    mut c = d.first[node];
    limit[c >= 0][c = d.next[c]] {
        if[!strings::equal[doc::kind_name[d.kind[c]], "string"]] {
            config_error["must be an array of strings"];
            return;
        };
        config_pattern[root, cat[[d.text_of[c]]], pats];
    };
}

// a TOML file's root in d, or -1 when it cannot be read or does not parse
func parse_toml[d: inout doc::document, p: str] return[i64] {
    match file::load[p] {
        Ok[x] => {
            match toml::parse[d, cat[[x[..]]], heap::default_allocator[]] {
                Ok[r] => { return r; },
                Err[e] => { return -1; },
            };
        },
        Err[e] => { return -1; },
    };
}

// the ignore array of a table (SIGMA.toml's [fmt.config], or a rules file's top)
func table_ignore[d: doc::document, tbl: i64, s: Settings] {
    expr ign = d.get[tbl, "ignore"];
    if[ign < 0] {
        return;
    };
    if[!strings::equal[doc::kind_name[d.kind[ign]], "array"]] {
        config_error["must be an array of strings"];
        return;
    };
    config_ignore[d, ign, s.root, s.pats];
}

// one rules file, a path relative to the project root
func read_rules[rel: str, s: Settings] {
    mut p = rel;
    if[!path::is_absolute[rel]] {
        set p = cat[[s.root, "/", rel]];
    };
    mut d     = doc::document_new[heap::default_allocator[]];
    expr root = parse_toml[d, p];
    if[root < 0] {
        report[cat[["sigc fmt: invalid fmt.rules in SIGMA.toml: '", rel, "' is not a readable TOML file\n"]]];
        set G_bad = true;
        return;
    };
    table_ignore[d, root, s];
}

/*
 * The settings governing p (a file, or a directory when is_dir): the
 * rules files SIGMA.toml's [fmt] rules names (a path or an array of paths,
 * relative to the SIGMA.toml; without it, fmt.rules beside the SIGMA.toml
 * when there is one), then [fmt.config]. Ignore paths are relative to the
 * project root wherever they are written.
 */
func load_settings[p: str, is_dir: bool] return[Settings] {
    mut s   = empty_settings[];
    mut dir = abs_of[p];
    if[!is_dir] {
        set dir = path::dirname[dir];
    };
    expr t = toml_up[dir];
    if[t.len == 0] {
        return s;
    };
    set s.root = cat[[path::dirname[t]]];
    mut d      = doc::document_new[heap::default_allocator[]];
    expr root  = parse_toml[d, t];
    if[root < 0] {
        return s; // a SIGMA.toml that does not parse is the compiler's report
    };
    expr fmt       = d.get[root, "fmt"];
    expr is_table  = fmt >= 0 && strings::equal[doc::kind_name[d.kind[fmt]], "table"];
    mut rules: i64 = -1;
    if[is_table] {
        set rules = d.get[fmt, "rules"];
    };
    if[rules < 0] {
        if[stat::is_file[cat[[s.root, "/fmt.rules"]]]] {
            read_rules["fmt.rules", s];
        };
    } elif[strings::equal[doc::kind_name[d.kind[rules]], "string"]] {
        read_rules[cat[[d.text_of[rules]]], s];
    } elif[strings::equal[doc::kind_name[d.kind[rules]], "array"]] {
        mut x = d.first[rules];
        limit[x >= 0][x = d.next[x]] {
            if[!strings::equal[doc::kind_name[d.kind[x]], "string"]] {
                report["sigc fmt: invalid fmt.rules in SIGMA.toml: must be a path or an array of paths\n"];
                set G_bad = true;
                break;
            };
            read_rules[cat[[d.text_of[x]]], s];
        };
    } else {
        report["sigc fmt: invalid fmt.rules in SIGMA.toml: must be a path or an array of paths\n"];
        set G_bad = true;
    };
    if[!is_table] {
        return s;
    };
    expr cfg = d.get[fmt, "config"];
    if[cfg >= 0 && strings::equal[doc::kind_name[d.kind[cfg]], "table"]] {
        table_ignore[d, cfg, s];
    };
    return s;
}

// is p left out by the settings?
func ignored[s: Settings, p: str, is_dir: bool] return[bool] {
    if[s.pats.count[] == 0] {
        return false;
    };
    mut target = abs_of[p];
    if[is_dir] {
        set target = cat[[target, "/"]];
    };
    over[k = 0 until s.pats.count[]] {
        expr pat = s.pats.get[k];
        if[strings::ends_with[pat, "/**"]] {
            expr n = pat.len as i64;
            if[strings::starts_with[target, pat[0 until n - 2]]] {
                return true;
            };
        } elif[strings::equal[target, pat]] {
            return true;
        };
    };
    return false;
}

// ---- the files -----------------------------------------------------------------

mut G_found: array[vector[str], 1];
mut G_cur: array[Settings, 1];

func visit[e: walk::Entry] return[walk::Action] {
    expr nm = path::file_name[e.path];
    if[walk::is_dir[e.kind]] {
        if[e.depth > 0 && walk::skip_dir[nm]] {
            return walk::Action.Skip;
        };
        if[ignored[G_cur[0], e.path, true]] {
            return walk::Action.Skip;
        };
        return walk::Action.Continue;
    };
    if[walk::is_source[nm] && !ignored[G_cur[0], e.path, false]] {
        mut v = G_found[0];
        push[v, cat[[e.path]]]; // Entry.path is the walk's own buffer
        set G_found[0] = v;
    };
    return walk::Action.Continue;
}

// v sorted bytewise, in place
func sort[v: vector[str]] {
    mut i: i64 = 1;
    limit[i < v.count[]][i += 1] {
        expr x     = v.get[i];
        mut j: i64 = i;
        limit[j > 0 && strings::compare[v.get[j - 1], x] > 0][j -= 1] {
            v.put[j, v.get[j - 1]];
        };
        v.put[j, x];
    };
}

// the .sig and .sigs files under d, sorted, minus the generated ones
func expand_dir[d: str, out: vector[str]] {
    set G_found[0] = new_list[];
    match walk::walk[d, visit] {
        Ok[n] => {},
        Err[e] => { report[cat[["sigc fmt: cannot walk ", d, "\n"]]]; },
    };
    mut v = G_found[0];
    sort[v];
    over[k = 0 until v.count[]] {
        mut keep = true;
        match file::load[v.get[k]] {
            Ok[src] => { set keep = !walk::is_generated[src]; },
            Err[e] => {}, // the compiler reports a file it cannot read
        };
        if[keep] {
            push[out, v.get[k]];
        };
    };
}

// ---- the diff ------------------------------------------------------------------

func show_diff[p: str, old: str, new: str] {
    match diff::lines[old, new] {
        Ok[d] => {
            match d.unified[old, new, p, p, 3] {
                Ok[s] => {
                    io::print[s[..]];
                    text::free[s];
                },
                Err[e] => { report[cat[["sigc fmt: cannot diff ", p, "\n"]]]; },
            };
            d.deinit[];
        },
        Err[e] => { report[cat[["sigc fmt: cannot diff ", p, "\n"]]]; },
    };
}

// ---- the formatter --------------------------------------------------------------

// the frontend, once per process: the formatter works on text, and
// std::syntax's text entry points are re-entrant once it has run
mut G_init: bool = false;

func nothing[p: syntax::Program] return[i64] {
    return 0;
}

func frontend[sigc: str] return[bool] {
    if[G_init] {
        return true;
    };
    syntax::use_sigc[sigc];
    if[syntax::parse_source[["/dev/null"], nothing] != 0] {
        return false;
    };
    set G_init = true;
    return true;
}

// the bytes of v as a string (nothing else owns them; v stays alive)
func text_of[v: vector[u8]] return[str] {
    @unsafe {
        return view[bitcast[v.data, ptr[u8]], v.len] as str;
    };
}

func put_byte[v: vector[u8], c: i64] {
    match v.push[(c) as u8] {
        Ok[x] => {},
        Err[e] => { panic["fmt: out of memory"]; },
    };
}

// the bytes of the result with a script's #! line in front
func with_head[head: str, body: vector[u8]] return[vector[u8]] {
    if[head.len == 0] {
        return body;
    };
    mut v = vector_new[u8][heap::default_allocator[]];
    over[i = 0 until head.len] {
        put_byte[v, head[i] as i64];
    };
    over[i = 0 until body.count[]] {
        put_byte[v, body.get[i] as i64];
    };
    return v;
}

// where a script's #! line ends (0: none)
func script_head[path: str, text: str] return[i64] {
    if[!strings::ends_with[path, ".sigs"] || text.len < 2] {
        return 0;
    };
    if[text[0] != 35 as u8 || text[1] != 33 as u8] {
        return 0;
    };
    mut k: i64 = 0;
    limit[k < text.len as i64 && text[k] != 10 as u8][k += 1] {};
    if[k < text.len as i64] {
        set k += 1;
    };
    return k;
}

func fmt_internal[path: str, what: str] {
    report[cat[[
        "sigc fmt: internal error: ",
        what,
        " for ",
        path,
        "; the file is left as it is (please report it)\n",
    ]]];
}

mut G_res: vector[u8]; // the formatted text, the #! line included

// format one text as path; false when it does not parse or the result failed
// its check (both reported). G_res holds the result.
func format[sigc: str, path: str, text: str] return[bool] {
    if[!frontend[sigc]] {
        report["sigc fmt: the frontend did not start\n"];
        return false;
    };
    expr k    = script_head[path, text];
    expr head = text[0 until k];
    expr body = text[k until text.len];
    if[!syntax::parses[path, body]] {
        return false; // the compiler reported it
    };
    expr ts  = syntax::lex_text[path, body];
    expr out = align[print[ts, body]];
    expr s   = text_of[out];
    if[!syntax::parses[path, s]] {
        fmt_internal[path, "the formatted source does not parse"];
        return false;
    };
    expr ot = syntax::lex_text[path, s];
    if[token_digest[ot, s] != token_digest[ts, body]] {
        fmt_internal[path, "formatting changed the tokens"];
        return false;
    };
    if[comment_digest[ot, s] != comment_digest[ts, body]] {
        fmt_internal[path, "formatting changed the comments"];
        return false;
    };
    set G_res = with_head[head, out];
    return true;
}

// a worker: format one file into another; the parent compares and renames
func one[] return[i64] {
    if[args::count[] < 5] {
        report["sigc fmt: --fmt-one takes SIGC, FILE and OUT\n"];
        return 2;
    };
    expr sigc = cat[[args::get[2]]];
    expr in   = cat[[args::get[3]]];
    expr out  = cat[[args::get[4]]];
    mut text  = "";
    match file::load[in] {
        Ok[s] => { set text = cat[[s[..]]]; },
        Err[e] => {
            report[cat[["sigc fmt: cannot read ", in, "\n"]]];
            return 2;
        },
    };
    if[!format[sigc, in, text]] {
        return 2;
    };
    match file::save[out, text_of[G_res]] {
        Ok[x] => {},
        Err[e] => {
            report[cat[["sigc fmt: cannot write ", out, "\n"]]];
            return 2;
        },
    };
    return 0;
}

/*
 * a worker for a batch: each FILE formatted into FILE.fmt~ (the parent
 * compares and renames). The frontend starts once, here; then the files are
 * formatted in forked children, each a run of files of at most RUN_BYTES of
 * source, that exit when done: their memory goes back at once, and the next
 * run starts from the started frontend again (an arena per run, as oxc's
 * allocator pool gives one per file; a fork per file costs ~6 ms).
 */
const RUN_BYTES: i64 = 131072;

func batch[] return[i64] {
    expr sigc = cat[[args::get[2]]];
    if[!frontend[sigc]] {
        report["sigc fmt: the frontend did not start\n"];
        return 2;
    };
    mut rc: i64 = 0;
    mut i: i64  = 3;
    expr n      = args::count[];
    limit[i < n] {
        // the run [i, j): at least one file
        mut j: i64    = i + 1;
        mut size: i64 = file_size[args::get[i]];
        limit[j < n && size + file_size[args::get[j]] <= RUN_BYTES][j += 1] {
            set size += file_size[args::get[j]];
        };
        expr pid = calls::sys_clone[17, 0, 0, 0, 0]; // fork: SIGCHLD, no thread flags
        if[pid == 0] {
            calls::sys_exit_group[format_run[sigc, i, j]];
        };
        mut r: i64 = 2;
        if[pid < 0] {
            set r = format_run[sigc, i, j]; // no process: here
        } else {
            match cmd::wait[pid] {
                Ok[c] => { set r = c; },
                Err[e] => {},
            };
        };
        if[r != 0] {
            set rc = 2;
        };
        set i = j;
    };
    return rc;
}

func file_size[p: str] return[i64] {
    match stat::metadata[p] {
        Ok[m] => { return m.len as i64; },
        Err[e] => { return 0; },
    };
}

// the arguments [i, j) formatted: 0, else 2
func format_run[sigc: str, i: i64, j: i64] return[i64] {
    mut rc: i64 = 0;
    over[k = i until j] {
        if[format_to_tmp[sigc, cat[[args::get[k]]]] != 0] {
            set rc = 2;
        };
    };
    return rc;
}

// FILE into FILE.fmt~: 0, else 2 (reported)
func format_to_tmp[sigc: str, in: str] return[i64] {
    mut text = "";
    match file::load[in] {
        Ok[s] => { set text = cat[[s[..]]]; },
        Err[e] => {
            report[cat[["sigc fmt: cannot read ", in, "\n"]]];
            return 2;
        },
    };
    if[!format[sigc, in, text]] {
        return 2;
    };
    match file::save[cat[[in, TMP_EXT]], text_of[G_res]] {
        Ok[x] => {},
        Err[e] => {
            report[cat[["sigc fmt: cannot write ", in, TMP_EXT, "\n"]]];
            return 2;
        },
    };
    return 0;
}

// ---- the result cache -------------------------------------------------------------

// SHA-256 of data, as lowercase hex
func sha_hex[data: str] return[str] {
    mut d: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, data as slice[u8], d[..]];
    mut h: array[u8, 64];
    match hexenc::hex_encode[d[..], h[..]] {
        Ok[n] => {},
        Err[e] => {},
    };
    return cat[[h[..] as str]];
}

// a file's identity: device, inode, size, mtime ("" when it is not there)
func stat_id[p: str] return[str] {
    match stat::metadata[p] {
        Ok[m] => { return cat[[
            num_s[m.dev],
            ".",
            num_s[m.ino],
            ".",
            num_s[m.len],
            ".",
            num_s[m.modified_secs],
            ".",
            num_s[m.modified_nanos],
        ]]; },
        Err[e] => { return ""; },
    };
}

/*
 * .sigma-cache/fmt-ok/<tool>/<text>: an empty file saying that a text is
 * formatted, as ruff's cache does. <tool> hashes this program's and the
 * compiler's identity, so a changed formatter starts over; <text> hashes
 * the file's extension (a .sigs keeps its #! line) and its text. A file
 * whose text is known formatted is not formatted again.
 */
mut G_okdir: str = "";

func ok_dir[sigc: str] return[str] {
    if[G_okdir.len == 0] {
        expr tool   = sha_hex[cat[[stat_id[args::get[0]], "\n", stat_id[sigc], "\n"]]];
        set G_okdir = cat[[".sigma-cache/fmt-ok/", tool[0 until 32], "/"]];
        expr d      = G_okdir[0 until G_okdir.len - 1];
        if[!stat::is_dir[d]] {
            match dir::create_dir_all[d] {
                Ok[x] => {},
                Err[e] => {},
            };
            prune_others[".sigma-cache/fmt-ok", tool[0 until 32]];
        };
    };
    return G_okdir;
}

// a new <tool> directory under root: the other tools' records are stale
// (an older runner or compiler wrote them), so they go
func prune_others[root: str, keep: str] {
    match dir::list[root] {
        Ok[l] => {
            expr t      = cat[[l[..]]];
            mut at: i64 = 0;
            limit[at < t.len as i64] {
                mut e: i64 = at;
                limit[e < t.len as i64 && t[e] != 10 as u8][e += 1] {};
                expr nm = t[at until e] as str;
                if[nm.len > 0 && !strings::equal[nm, keep]] {
                    match dir::remove_dir_all[cat[[root, "/", nm]]] {
                        Ok[x] => {},
                        Err[er] => {},
                    };
                };
                set at = e + 1;
            };
        },
        Err[e] => {},
    };
}

func ok_key[p: str, text: str] return[str] {
    expr ext = path::extension[p];
    return sha_hex[cat[[ext, "\n", text]]];
}

func ok_known[sigc: str, key: str] return[bool] {
    return stat::exists[cat[[ok_dir[sigc], key]]];
}

func ok_note[sigc: str, key: str] {
    match file::save[cat[[ok_dir[sigc], key]], ""] {
        Ok[x] => {},
        Err[e] => {}, // only a cache
    };
}

// standard input to standard output, and the modes that only report on it
func fmt_stdin[sigc: str, mode: i64] return[i64] {
    mut src = "";
    match file::read_all[0] {
        Ok[s] => { set src = cat[[s[..]]]; },
        Err[e] => {
            report["sigc fmt: cannot read standard input\n"];
            return 2;
        },
    };
    if[!format[sigc, "<stdin>", src]] {
        return 2;
    };
    expr out  = text_of[G_res];
    expr same = strings::equal[src, out];
    if[mode == FMT_CHECK] {
        if[same] {
            return 0;
        };
        return 1;
    };
    if[mode == FMT_LIST] {
        if[!same] {
            report["<stdin>\n"];
        };
        return 0;
    };
    if[mode == FMT_DIFF] {
        if[!same] {
            show_diff["<stdin>", src, out];
        };
        return 0;
    };
    io::print[out];
    return 0;
}

// sigc fmt [options] [paths...] with the options above (without the program
// name, and with --sigc when the wrapper passes it)
func run[av: vector[str]] return[i64] {
    mut mode: i64 = FMT_WRITE;
    mut to_stdin  = false;
    mut jobs: i64 = proc::nprocs[];
    mut sigc      = "";
    mut paths     = new_list[];
    mut missing   = false;
    expr n        = av.count[];
    mut i: i64    = 0;
    limit[i < n][i += 1] {
        expr a = av.get[i];
        if[strings::equal[a, "--check"]] {
            set mode = FMT_CHECK;
        } elif[strings::equal[a, "-l"] || strings::equal[a, "--list"]] {
            set mode = FMT_LIST;
        } elif[strings::equal[a, "--diff"] || strings::equal[a, "-d"]] {
            set mode = FMT_DIFF;
        } elif[strings::equal[a, "--stdin"] || strings::equal[a, "-"]] {
            set to_stdin = true;
        } elif[strings::equal[a, "--stdout"]] {
            // standard output is where --stdin writes anyway
        } elif[strings::equal[a, "-j"] && i + 1 < n] {
            set i += 1;
            match strings::parse_i64[av.get[i]] {
                Ok[j] => { set jobs = j; },
                Err[e] => { set jobs = 0; },
            };
        } elif[strings::equal[a, "--sigc"] && i + 1 < n] {
            set i += 1;
            set sigc = av.get[i];
        } elif[strings::equal[a, "-h"] || strings::equal[a, "--help"]] {
            io::print[USAGE];
            return 0;
        } elif[a.len > 0 && a[0] == 45 as u8] {
            report[cat[["sigc fmt: unknown option ", a, "\n", USAGE]]];
            return 2;
        } else {
            push[paths, a];
        };
    };
    if[sigc.len == 0] {
        set sigc = "sigc";
    };
    if[to_stdin || paths.count[] == 0] {
        if[paths.count[] > 0] {
            report["sigc fmt: --stdin takes no paths\n"];
            return 2;
        };
        return fmt_stdin[sigc, mode];
    };
    mut files = new_list[];
    over[k = 0 until paths.count[]] {
        expr p = paths.get[k];
        match walk::kind_of[p] {
            Ok[kind] => {
                if[walk::is_dir[kind]] {
                    set G_cur[0] = load_settings[p, true];
                    if[!G_bad && !ignored[G_cur[0], p, true]] {
                        expand_dir[p, files];
                    };
                } else {
                    set G_cur[0] = load_settings[p, false];
                    if[!G_bad && !ignored[G_cur[0], p, false]] {
                        push[files, cat[[p]]];
                    };
                };
            },
            Err[e] => {
                report[cat[["sigc fmt: no such file or directory: ", p, "\n"]]];
                set missing = true;
            },
        };
    };
    if[G_bad] {
        return 2;
    };
    if[jobs < 1] {
        set jobs = 1;
    };
    expr self = args::get[0];
    expr nf   = files.count[] as i64;
    expr t0   = time::nanos[];
    progress::begin["sigc fmt", "files", nf];
    // files whose text is known formatted are done; the rest are formatted
    mut todo       = new_list[];
    mut known: i64 = 0;
    over[k = 0 until files.count[]] {
        expr p   = files.get[k];
        mut seen = false;
        match file::load[p] {
            Ok[s] => { set seen = ok_known[sigc, ok_key[p, s[..] as str]]; },
            Err[e] => {},
        };
        if[seen] {
            set known += 1;
        } else {
            push[todo, p];
        };
    };
    // a worker formats a batch: in a row, ceil(files / (jobs * 4)), at most 32
    expr nt       = todo.count[] as i64;
    mut bmax: i64 = (nt + jobs * 4 - 1) / (jobs * 4);
    if[bmax > 32] {
        set bmax = 32;
    };
    if[bmax < 1] {
        set bmax = 1;
    };
    mut ps = proc::procs_new[jobs];
    mut c  = cmd::new_with[progress::child_env[]];
    cmd::set_echo[false];
    progress::phase["formatting"];
    mut k: i64 = 0;
    limit[k < nt] {
        progress::count[known + ps.finished[] * bmax, nf];
        mut e = k + bmax;
        if[e > nt] {
            set e = nt;
        };
        c.arg[self];
        c.arg["--fmt-batch"];
        c.arg[sigc];
        over[b = k until e] {
            drop_tmp[cat[[todo.get[b], TMP_EXT]]]; // a copy left by an interrupted run is not a result
            c.arg[todo.get[b]];
        };
        match ps.run[c] {
            Ok[pid] => {},
            Err[er] => { report[cat[["sigc fmt: cannot run ", self, "\n"]]]; },
        };
        set k = e;
    };
    limit[ps.count[] > 0] {
        ps.wait_one[];
        progress::count[known + ps.finished[] * bmax, nf];
    };
    match ps.wait_all[] {
        Ok[x] => {},
        Err[e] => {}, // a file that did not format reported itself
    };
    progress::phase["writing"];
    ps.deinit[];
    mut changed: i64 = 0;
    mut failed: i64  = 0;
    over[k2 = 0 until todo.count[]] {
        expr p       = todo.get[k2];
        expr tmp     = cat[[p, TMP_EXT]];
        mut old      = "";
        mut new      = "";
        mut have_old = false;
        mut have_new = false;
        match file::load[p] {
            Ok[s] => { set old = cat[[s[..]]]; set have_old = true; },
            Err[e] => {},
        };
        match file::load[tmp] {
            Ok[s] => { set new = cat[[s[..]]]; set have_new = true; },
            Err[e] => {},
        };
        if[!have_new] {
            set failed += 1;
        } elif[!have_old] {
            report[cat[["sigc fmt: cannot read ", p, "\n"]]];
            drop_tmp[tmp];
            set failed += 1;
        } elif[strings::equal[old, new]] {
            drop_tmp[tmp];
            ok_note[sigc, ok_key[p, old]];
        } else {
            set changed += 1;
            if[mode == FMT_CHECK || mode == FMT_LIST] {
                io::print[cat[[p, "\n"]]];
                drop_tmp[tmp];
            } elif[mode == FMT_DIFF] {
                show_diff[p, old, new];
                drop_tmp[tmp];
            } else {
                match link::rename[tmp, p] {
                    Ok[x] => { ok_note[sigc, ok_key[p, new]]; },
                    Err[e] => {
                        report[cat[["sigc fmt: cannot write ", p, "\n"]]];
                        drop_tmp[tmp];
                        set failed += 1;
                    },
                };
            };
        };
    };
    mut what = "reformatted";
    if[mode != FMT_WRITE] {
        set what = "to reformat";
    };
    progress::end[failed == 0 && !missing && !(mode == FMT_CHECK && changed > 0), cat[[
        "fmt {bar} ",
        num_s[nf],
        " files · ",
        num_s[changed],
        " ",
        what,
        " (",
        num_s[(time::nanos[] - t0) / 1000000 / 1000],
        ".",
        num_s[(time::nanos[] - t0) / 1000000 % 1000 / 100],
        "s)",
    ]]];
    if[failed > 0 || missing] {
        return 2;
    };
    if[mode == FMT_CHECK && changed > 0] {
        return 1;
    };
    return 0;
}

func num_s[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

// the arguments from index first on, as run[] wants them
func argv[first: i64] return[vector[str]] {
    mut v = new_list[];
    over[i = first until args::count[]] {
        push[v, args::get[i]];
    };
    return v;
}

// the default driver's entry: sigc fmt [options] (args::get[0] is the program)
func run_args[] return[i64] {
    if[args::count[] >= 2 && strings::equal[args::get[1], "--fmt-one"]] {
        return one[];
    };
    if[args::count[] >= 4 && strings::equal[args::get[1], "--fmt-batch"]] {
        return batch[];
    };
    return run[argv[1]];
}
