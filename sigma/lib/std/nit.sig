/*
 * std/nit — the driver of the linter (book 27.13): which files, which levels,
 * how many at once, --fix. `sigc nit` only runs a program: ./nit.sig when
 * the project has one, else the toolchain's std/nit/driver.sig, whose main
 * calls run[] (the arguments as given) or lint[] with a list of its own.
 *
 *   [paths...]                 the files to lint; a directory means every .sig
 *                              and .sigs under it, minus generated files and
 *                              dot/build/bootstrap/frozen/third_party dirs
 *   -A NAME / -W NAME / -D NAME   allow, warn or deny a lint or a group
 *                              (applied after the nit rules; later flags win)
 *   -t ARCH / --root DIR / -L DIR   target, project root and module search paths
 *   -j N                       files at once (default: the CPUs)
 *   --pedantic                 the pedantic group at warn
 *   --deny-warnings            every lint still at warn is an error (CI)
 *   --fix                      apply machine-applicable edits; refused on a git
 *                              work tree with uncommitted changes unless
 *                              --allow-dirty
 *   --list                     every lint: code, name, group, default level
 *   --sigc PATH                the compiler (sigc nit passes itself)
 *
 * run[] and lint[] are called by a nit runner: a program that links the
 * frontend and the lints (std/nit/driver.sig). Each file is linted by the
 * runner itself, a batch of files per process (`RUNNER --nit-one SIGC FILE...
 * --nit [--nit-level name=level]...`), and the table comes from `RUNNER --nit-list`.
 * The driver reads the nit rules for the SIGMA.toml governing each file
 * (the files its [nit] rules names, else nit.rules beside it, then its own
 * [nit] / [nit.config]) and passes them on as --nit-level / --nit-config flags (D047 for a bad
 * entry); the lints never read SIGMA.toml.
 *
 * Exit status: 0 clean, 1 when a lint at deny level fired or a file has
 * errors, 2 for a usage error.
 */

use[std::io];
use[std::core::strings];
use[std::collections::text];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::alloc::heap];
use[std::fs::file];
use[std::fs::path];
use[std::build::walk];
use[std::process::cmd];
use[std::process::args];
use[std::process::env];
use[std::process::proc];
use[std::process::progress];
use[std::time];
use[std::fs::stat];
use[std::fs::dir];
use[std::encoding::toml];
use[std::encoding::document as doc];
use[std::zork];
use[std::crypto::hash];
use[std::crypto::encoding as hexenc];
use[hashmap, hashmap_str from std::collections::hashmap];

const USAGE: str = "usage: sigc nit [-A|-W|-D LINT]... [-t ARCH] [--root DIR] [-L DIR] [-Z OPT] [-j N]\n       [--pedantic] [--deny-warnings] [--fix [--allow-dirty]] [--list] [paths...]\n";

// ---- strings ------------------------------------------------------------------

// the concatenation, on the heap (it lives until the program ends)
func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["nit: out of memory"]; },
    };
    return "";
}

func push[v: vector[str], s: str] {
    match v.push[s] {
        Ok[n] => {},
        Err[e] => { panic["nit: out of memory"]; },
    };
}

func new_list[] return[vector[str]] {
    return vector_new[str][heap::default_allocator[]];
}

// ---- the files ------------------------------------------------------------------

mut G_found: array[vector[str], 1];

func visit[e: walk::Entry] return[walk::Action] {
    expr nm = path::file_name[e.path];
    if[walk::is_dir[e.kind]] {
        if[e.depth > 0 && walk::skip_dir[nm]] {
            return walk::Action.Skip;
        };
        return walk::Action.Continue;
    };
    if[walk::is_source[nm]] {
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

// the files a path names: itself, or the lintable files under a directory
// (generated ones left out), sorted; false when the path does not exist
func expand[p: str, out: vector[str]] return[bool] {
    match walk::kind_of[p] {
        Ok[k] => {
            if[!walk::is_dir[k]] {
                push[out, p];
                return true;
            };
        },
        Err[e] => { return false; },
    };
    set G_found[0] = new_list[];
    match walk::walk[p, visit] {
        Ok[n] => {},
        Err[e] => {
            io::eprint[["sigc nit: cannot walk ", p, "\n"]];
            return false;
        },
    };
    mut v = G_found[0];
    sort[v];
    over[i = 0 until v.count[]] {
        match file::load[v.get[i]] {
            Ok[src] => {
                if[!walk::is_generated[src]] {
                    push[out, v.get[i]];
                };
            },
            Err[e] => { push[out, v.get[i]]; }, // the compiler reports it
        };
    };
    return true;
}

// ---- the lints the compiler knows ------------------------------------------

// `RUNNER --nit-list`: one line per lint, CODE \t name \t group \t level \t text
func lint_table[sigc: str] return[str] {
    mut c = cmd::new_with[progress::child_env[]];
    c.arg[worker[]];
    c.arg["--nit-list"];
    match c.output[] {
        Ok[s] => { return s; },
        Err[e] => {
            io::eprint[["sigc nit: ", worker[], " --nit-list failed: ", cmd::describe[e], "\n"]];
        },
    };
    return "";
}

// field f (0-based, tab-separated) of line
func field[line: str, f: i64] return[str] {
    mut at: i64 = 0;
    mut k: i64  = 0;
    expr n      = line.len as i64;
    limit[k < f && at < n] {
        if[line[at] == 9 as u8] {
            set k += 1;
        };
        set at += 1;
    };
    mut e: i64 = at;
    limit[e < n && line[e] != 9 as u8][e += 1] {};
    return line[at until e] as str;
}

func lines_of[s: str] return[vector[str]] {
    mut v       = new_list[];
    mut at: i64 = 0;
    expr n      = s.len as i64;
    limit[at < n] {
        mut e: i64 = at;
        limit[e < n && s[e] != 10 as u8][e += 1] {};
        if[e > at] {
            push[v, s[at until e] as str];
        };
        set at = e + 1;
    };
    return v;
}

// is name a lint, a lint's code, a group, or "all"?
func known[table: vector[str], name: str] return[bool] {
    if[strings::equal[name, "all"]] {
        return true;
    };
    over[i = 0 until table.count[]] {
        expr l = table.get[i];
        if[strings::equal[field[l, 0], name] || strings::equal[field[l, 1], name] || strings::equal[field[l, 2], name]] {
            return true;
        };
    };
    return false;
}

func pad[b: inout text::builder, s: str, w: i64] {
    mut k = s.len as i64;
    mut t = s;
    match b.append[t] {
        Ok[x] => {},
        Err[e] => { panic["nit: out of memory"]; },
    };
    limit[k < w][k += 1] {
        match b.append[" "] {
            Ok[x] => {},
            Err[e] => { panic["nit: out of memory"]; },
        };
    };
}

// --list: the table, aligned
func list[table: vector[str]] return[i64] {
    mut b = text::builder_new[heap::default_allocator[]];
    over[i = 0 until table.count[]] {
        expr l    = table.get[i];
        expr code = field[l, 0];
        pad[b, code, code.len as i64 + 2];
        pad[b, field[l, 1], 26 - code.len as i64];
        pad[b, field[l, 2], 13];
        pad[b, field[l, 3], 7];
        pad[b, field[l, 4], 0];
        pad[b, "\n", 0];
    };
    match b.to_owned[] {
        Ok[s] => { io::print[s[..]]; },
        Err[e] => { panic["nit: out of memory"]; },
    };
    return 0;
}

// ---- the run ------------------------------------------------------------------

// git reports uncommitted changes (false: clean, no git, no work tree)
func git_dirty[] return[bool] {
    mut c = cmd::new_with[progress::child_env[]];
    c.arg["git"];
    c.arg["diff"];
    c.arg["--quiet"];
    c.arg["HEAD"];
    c.stdout["/dev/null"];
    c.stderr["/dev/null"];
    match c.status[] {
        Ok[k] => { return k == 1; },
        Err[e] => {},
    };
    return false;
}

func level_word[flag: str] return[str] {
    if[strings::equal[flag, "-A"]] { return "allow"; };
    if[strings::equal[flag, "-W"]] { return "warn"; };
    if[strings::equal[flag, "-D"]] { return "deny"; };
    return "";
}

// the compiler: --sigc PATH, else $SIGC, else sigc on PATH
func sigc_path[av: vector[str]] return[str] {
    over[i = 0 until av.count[] - 1] {
        if[strings::equal[av.get[i], "--sigc"]] {
            return av.get[i + 1];
        };
    };
    expr e = env::get["SIGC"];
    if[e.len > 0] {
        return e;
    };
    return "sigc";
}

// the program that links the lints (this one: a nit runner, std/nit/driver.sig)
func worker[] return[str] {
    return args::get[0];
}

// lint with the arguments in av (the options above, without the program name)
func lint[av: vector[str]] return[i64] {
    cmd::set_echo[false];
    expr sigc      = sigc_path[av];
    mut jobs: i64  = proc::nprocs[];
    mut paths      = new_list[];
    mut levels     = new_list[]; // "name=level" for each child
    mut pass       = new_list[]; // -t / --root / -L / --fix for each child
    mut deny_warn  = false;
    mut fix        = false;
    mut dirty_ok   = false;
    mut table      = new_list[];
    mut have_table = false;
    expr n         = av.count[];
    mut i: i64     = 0;
    limit[i < n][i += 1] {
        expr a  = av.get[i];
        expr lw = level_word[a];
        if[lw.len > 0 && i + 1 < n] {
            set i += 1;
            expr nm = av.get[i];
            if[!have_table] {
                set table      = lines_of[lint_table[sigc]];
                set have_table = true;
            };
            if[!known[table, nm]] {
                io::eprint[["sigc nit: no lint or group named ", nm, " (sigc nit --list shows them)\n"]];
                return 2;
            };
            push[levels, cat[[nm, "=", lw]]];
        } elif[(strings::equal[a, "-t"] || strings::equal[a, "--root"] || strings::equal[a, "-L"] || strings::equal[a, "-Z"]) && i + 1 < n] {
            push[pass, a];
            set i += 1;
            push[pass, av.get[i]];
            if[strings::equal[a, "--root"]] {
                set G_root = av.get[i];
            };
        } elif[strings::equal[a, "--sigc"] && i + 1 < n] {
            set i += 1;
        } elif[strings::equal[a, "--pedantic"]] {
            push[levels, "pedantic=warn"];
        } elif[strings::equal[a, "--deny-warnings"]] {
            set deny_warn = true;
        } elif[strings::equal[a, "--fix"]] {
            set fix = true;
        } elif[strings::equal[a, "--allow-dirty"]] {
            set dirty_ok = true;
        } elif[strings::equal[a, "--list"]] {
            return list[lines_of[lint_table[sigc]]];
        } elif[strings::equal[a, "-j"] && i + 1 < n] {
            set i += 1;
            match strings::parse_i64[av.get[i]] {
                Ok[j] => { set jobs = j; },
                Err[e] => { set jobs = 0; },
            };
        } elif[strings::equal[a, "-h"] || strings::equal[a, "--help"]] {
            io::print[USAGE];
            return 0;
        } elif[a.len > 0 && a[0] == 45 as u8] {
            io::eprint[["sigc nit: unknown option ", a, "\n", USAGE]];
            return 2;
        } else {
            push[paths, a];
        };
    };
    if[paths.count[] == 0] {
        io::eprint[[USAGE]];
        return 2;
    };
    mut files = new_list[];
    mut bad   = false;
    over[k = 0 until paths.count[]] {
        if[!expand[paths.get[k], files]] {
            io::eprint[["sigc nit: no such file or directory: ", paths.get[k], "\n"]];
            set bad = true;
        };
    };
    if[jobs < 1] {
        set jobs = 1;
    };
    if[deny_warn] {
        // after every other level: what still warns is an error
        push[levels, "warnings=deny"];
    };
    if[fix] {
        if[!dirty_ok && git_dirty[]] {
            io::eprint[["sigc nit --fix: the git working tree has uncommitted changes; commit or stash them first, or pass --allow-dirty\n"]];
            return 2;
        };
        push[pass, "--fix"];
    };
    if[!have_table] {
        set table      = lines_of[lint_table[sigc]];
        set have_table = true;
    };
    mut ps  = proc::procs_new[jobs];
    expr nf = files.count[] as i64;
    expr t0 = time::nanos[];
    // the result cache: a file linted before, whose text, settings and every
    // module its check read are unchanged, is not linted again: its reports
    // and status are replayed
    mut memo       = hashmap_str[i64][heap::default_allocator[]];
    expr okdir     = ok_dir[sigc];
    mut todo       = new_list[];
    mut keys       = new_list[]; // todo's keys ("" under --fix)
    mut known: i64 = 0;
    over[k = 0 until files.count[]] {
        expr f  = files.get[k];
        mut key = "";
        if[!fix] {
            set key = ok_key[f, settings_of[config_flags[f, table], levels, pass]];
        };
        if[key.len > 0 && ok_valid[memo, cat[[okdir, key]]]] {
            // the reports it had, again
            set known += 1;
            if[G_hit_text.len > 0] {
                io::eprint[[G_hit_text]];
            };
            if[G_hit_rc != 0] {
                set bad = true;
            };
        } else {
            push[todo, f];
            push[keys, key];
        };
    };
    expr nt = todo.count[] as i64;
    /*
     * a worker lints a batch: one compile of the whole program checks every
     * file of it, where one per file parsed and checked the same imports
     * again each time. A batch is files in a row under the same SIGMA.toml,
     * none a main program or a script; --fix lints one file a worker.
     */
    mut bmax: i64 = (nt + jobs * 4 - 1) / (jobs * 4);
    if[bmax > 24] {
        set bmax = 24;
    };
    // SIGMA_NIT_BATCH=N: at most N files a worker (1: the old one per file)
    match strings::parse_i64[env::get["SIGMA_NIT_BATCH"]] {
        Ok[v] => { set bmax = v; },
        Err[e] => {},
    };
    if[bmax < 1 || fix] {
        set bmax = 1;
    };
    progress::begin["sigc nit", "files", nf];
    progress::phase["linting"];
    mut depfs    = new_list[]; // each batch's SIGMA_NIT_DEPS file
    expr run_tag = num_s[time::nanos[]];
    mut k: i64   = 0;
    limit[k < nt] {
        progress::count[known + ps.finished[] * bmax, nf];
        expr f0 = todo.get[k];
        mut e   = k + 1;
        if[bmax > 1 && batchable[f0]] {
            expr t0f = toml_for[f0];
            limit[e < nt && e - k < bmax && batchable[todo.get[e]] && strings::equal[toml_for[todo.get[e]], t0f]][e += 1] {};
        };
        expr df = cat[[okdir, "run.", run_tag, ".", num_s[k]]];
        push[depfs, df];
        mut c = cmd::new_with[cat[[progress::child_env[], "SIGMA_NIT_DEPS=", df, "\n"]]];
        c.arg[worker[]];
        c.arg["--nit-one"];
        c.arg[sigc];
        over[b = k until e] {
            c.arg[todo.get[b]];
        };
        c.arg["--nit"];
        // SIGMA.toml's [nit] first: the command line's levels win
        expr cf = config_flags[f0, table];
        over[l = 0 until cf.count[]] {
            c.arg[cf.get[l]];
        };
        over[l = 0 until levels.count[]] {
            c.arg["--nit-level"];
            c.arg[levels.get[l]];
        };
        over[l = 0 until pass.count[]] {
            c.arg[pass.get[l]];
        };
        match ps.run[c] {
            Ok[x] => {},
            Err[er] => { set bad = true; },
        };
        set k = e;
    };
    limit[ps.count[] > 0] {
        ps.wait_one[];
        progress::count[known + ps.finished[] * bmax, nf];
    };
    match ps.wait_all[] {
        Ok[x] => {},
        Err[e] => { set bad = true; },
    };
    if[ps.signaled[] > 0] {
        // a crash says nothing by itself: without this only the ✗ shows
        io::eprint[[
            "sigc nit: the linter crashed (",
            num_s[ps.signaled[]],
            " worker(s) killed by a signal); SIGMA_NIT_BATCH=1 lints one file a worker to find which\n",
        ]];
    };
    if[!fix] {
        ok_record[memo, okdir, todo, keys, depfs];
    };
    progress::end[!(bad || G_config_bad), cat[[
        "nit {bar} ",
        num_s[nf],
        " files (",
        secs_s[(time::nanos[] - t0) / 1000000],
        ")",
    ]]];
    if[bad || G_config_bad] {
        return 1;
    };
    return 0;
}

// ---- the result cache ----------------------------------------------------------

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

/*
 * .sigma-cache/nit-ok/<tool>/<key>: a file nit linted, as ruff caches
 * diagnostics: "rc N", one line per module its check read ("SHA PATH"),
 * "@@", then what it reported. <tool> hashes this program's and the
 * compiler's identity; <key> the file's absolute path, its settings
 * (levels, config, target, paths) and its text. While every module listed
 * has the same text the record stands: its reports and status are replayed.
 */
func ok_dir[sigc: str] return[str] {
    expr tool = sha_hex[cat[[stat_id[args::get[0]], "\n", stat_id[sigc], "\n"]]];
    expr d    = cat[[".sigma-cache/nit-ok/", tool[0 until 32]]];
    if[!stat::is_dir[d]] {
        match dir::create_dir_all[d] {
            Ok[x] => {},
            Err[e] => {},
        };
        prune_others[".sigma-cache/nit-ok", tool[0 until 32]];
    };
    return cat[[d, "/"]];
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

func settings_of[cf: vector[str], levels: vector[str], pass: vector[str]] return[str] {
    mut s = "";
    over[i = 0 until cf.count[]] {
        set s = cat[[s, cf.get[i], "\n"]];
    };
    over[i = 0 until levels.count[]] {
        set s = cat[[s, "L", levels.get[i], "\n"]];
    };
    over[i = 0 until pass.count[]] {
        set s = cat[[s, "P", pass.get[i], "\n"]];
    };
    return s;
}

func ok_key[f: str, settings: str] return[str] {
    match file::load[f] {
        Ok[t] => { return sha_hex[cat[[abs_of[f], "\n", settings, "\n", t[..] as str]]]; },
        Err[e] => { return ""; },
    };
}

// a module's text hash, once per run (memo: path -> index in G_shas)
mut G_shas = vector_new[str][heap::default_allocator[]];

func dep_sha[memo: hashmap[str, i64], p: str] return[str] {
    expr i = memo.get_or[p, 0 - 1];
    if[i >= 0] {
        return G_shas.get[i];
    };
    mut v = "missing";
    if[stat::is_dir[p]] {
        // a directory package: its entries' hashes, in sorted order
        set v = sha_hex[dir_digest[memo, p]];
    } else {
        match file::load[p] {
            Ok[t] => {
                expr text = cat[[t[..]]];
                set v     = sha_hex[text];
            },
            Err[e] => {},
        };
    };
    match memo.put[cat[[p]], G_shas.count[] as i64] {
        Ok[x] => {},
        Err[e] => {},
    };
    match G_shas.push[v] {
        Ok[x] => {},
        Err[e] => {},
    };
    return v;
}

// a hit's stored result (ok_valid)
mut G_hit_rc: i64 = 0;
mut G_hit_text    = "";

// one line of t from at: [at, end)
func line_end_at[t: str, at: i64] return[i64] {
    mut e: i64 = at;
    limit[e < t.len as i64 && t[e] != 10 as u8][e += 1] {};
    return e;
}

// "NAME SHA" for each .sig file or directory in d, sorted by name
func dir_digest[memo: hashmap[str, i64], d: str] return[str] {
    mut names = new_list[];
    match dir::list[d] {
        Ok[l] => {
            expr t      = cat[[l[..]]];
            mut at: i64 = 0;
            limit[at < t.len as i64] {
                expr e = line_end_at[t, at];
                if[e > at] {
                    push[names, t[at until e] as str];
                };
                set at = e + 1;
            };
        },
        Err[e] => { return "missing"; },
    };
    sort[names];
    mut out = "";
    over[i = 0 until names.count[]] {
        expr nm = names.get[i];
        expr fp = cat[[d, "/", nm]];
        if[strings::ends_with[nm, ".sig"] || (nm[0] != 46 as u8 && stat::is_dir[fp])] {
            set out = cat[[out, nm, " ", dep_sha[memo, fp], "\n"]];
        };
    };
    return out;
}

// is the record at r there, with every module it lists unchanged? Its exit
// status and reports are then in G_hit_rc / G_hit_text.
func ok_valid[memo: hashmap[str, i64], r: str] return[bool] {
    mut t = "";
    match file::load[r] {
        Ok[x] => { set t = cat[[x[..]]]; },
        Err[e] => { return false; },
    };
    expr n = t.len as i64;
    if[n < 6 || !strings::starts_with[t, "rc "]] {
        return false;
    };
    mut e = line_end_at[t, 0];
    match strings::parse_i64[t[3 until e] as str] {
        Ok[v] => { set G_hit_rc = v; },
        Err[er] => { return false; },
    };
    mut at: i64 = e + 1;
    limit[at < n] {
        set e = line_end_at[t, at];
        if[e - at == 2 && t[at] == 64 as u8 && t[at + 1] == 64 as u8] {
            // "@@": the reports follow
            if[e + 1 <= n] {
                set G_hit_text = t[e + 1 until n] as str;
            } else {
                set G_hit_text = "";
            };
            return true;
        };
        // "SHA PATH" (SHA may be "missing")
        mut sp: i64 = at;
        limit[sp < e && t[sp] != 32 as u8][sp += 1] {};
        if[sp >= e] {
            return false;
        };
        expr want = t[at until sp] as str;
        expr p    = t[sp + 1 until e] as str;
        if[!strings::equal[dep_sha[memo, p], want]] {
            return false;
        };
        set at = e + 1;
    };
    return false; // no "@@": a record cut short
}

// after the workers: a record for each file a worker linted and reported on
func ok_record[memo: hashmap[str, i64], okdir: str, todo: vector[str], keys: vector[str], depfs: vector[str]] {
    over[i = 0 until depfs.count[]] {
        expr df = depfs.get[i];
        mut t   = "";
        match file::load[df] {
            Ok[x] => { set t = cat[[x[..]]]; },
            Err[e] => { continue; },
        };
        drop_file[df];
        // the modules first, then a record for each file
        mut deps    = "";
        mut at: i64 = 0;
        expr n      = t.len as i64;
        limit[at < n] {
            expr e = line_end_at[t, at];
            if[e - at > 4 && strings::starts_with[t[at until e] as str, "dep "]] {
                expr p   = t[at + 4 until e] as str;
                set deps = cat[[deps, dep_sha[memo, p], " ", p, "\n"]];
            };
            set at = e + 1;
        };
        set at = 0;
        limit[at < n] {
            expr e = line_end_at[t, at];
            if[e - at > 5 && strings::starts_with[t[at until e] as str, "file "]] {
                // file PATH RC CAPTURE (PATH and CAPTURE hold no spaces here)
                expr line   = t[at + 5 until e] as str;
                mut s1: i64 = 0;
                limit[s1 < line.len as i64 && line[s1] != 32 as u8][s1 += 1] {};
                mut s2: i64 = s1 + 1;
                limit[s2 < line.len as i64 && line[s2] != 32 as u8][s2 += 1] {};
                if[s2 < line.len as i64 && deps.len > 0] {
                    expr p   = line[0 until s1] as str;
                    expr rc  = line[s1 + 1 until s2] as str;
                    expr cap = line[s2 + 1 until line.len] as str;
                    mut rep  = "";
                    match file::load[cap] {
                        Ok[x] => { set rep = cat[[x[..]]]; },
                        Err[er] => {},
                    };
                    drop_file[cap];
                    if[strings::equal[rc, "0"] || strings::equal[rc, "1"]] {
                        ok_save[okdir, todo, keys, p, cat[["rc ", rc, "\n", deps, "@@\n", rep]]];
                    };
                };
            };
            set at = e + 1;
        };
    };
}

// the record of the file whose absolute path is p
func ok_save[okdir: str, todo: vector[str], keys: vector[str], p: str, rec: str] {
    over[j = 0 until todo.count[]] {
        if[keys.get[j].len > 0 && strings::equal[abs_of[todo.get[j]], p]] {
            match file::save[cat[[okdir, keys.get[j]]], rec] {
                Ok[x] => {},
                Err[er] => {}, // only a cache
            };
        };
    };
}

func drop_file[p: str] {
    match dir::remove_file[p] {
        Ok[x] => {},
        Err[e] => {},
    };
}

// may f share a worker with others: not a script, no main of its own
func batchable[f: str] return[bool] {
    if[strings::ends_with[f, ".sigs"]] {
        return false;
    };
    match file::load[f] {
        Ok[src] => {
            expr t = src[..] as str;
            return !(strings::starts_with[
                t,
                "func main[",
            ] || strings::contains[t, "\nfunc main["] || strings::contains[t, " func main["]);
        },
        Err[e] => { return false; },
    };
}

func num_s[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

// 1.2s, or m:ss
func secs_s[ms: i64] return[str] {
    if[ms < 60000] {
        return cat[[num_s[ms / 1000], ".", num_s[ms % 1000 / 100], "s"]];
    };
    expr s = ms / 1000;
    mut z  = "";
    if[s % 60 < 10] {
        set z = "0";
    };
    return cat[[num_s[s / 60], ":", z, num_s[s % 60]]];
}

// ---- [nit] in SIGMA.toml ------------------------------------------------------

/*
 * The SIGMA.toml that governs a file: the nearest one up from its
 * directory, else the project's (--root DIR, else up from the working
 * directory). Its [nit] table becomes worker flags: levels as
 * --nit-level name=level (groups before lints, so a lint's own line wins
 * over its group's), [nit.config] as --nit-config key=value.
 */

store Config {
    path:  str;         // the SIGMA.toml
    flags: vector[str]; // --nit-level / --nit-config, value, ...
}

mut G_configs: array[vector[Config], 1];
mut G_configs_on: bool = false;
mut G_config_bad: bool = false; // an invalid entry was reported
mut G_root: str        = "";    // --root DIR

func configs[] return[vector[Config]] {
    if[!G_configs_on] {
        set G_configs[0] = vector_new[Config][heap::default_allocator[]];
        set G_configs_on = true;
    };
    return G_configs[0];
}

func abs_dir[file: str] return[str] {
    expr d = path::dirname[file];
    if[path::is_absolute[d]] {
        return d;
    };
    match dir::current_dir[] {
        Ok[cwd] => {
            if[strings::equal[d, "."]] {
                return cat[[cwd[..]]];
            };
            return cat[[cwd[..], "/", d]];
        },
        Err[e] => { return d; },
    };
}

// the SIGMA.toml in d or a directory above it, or ""
func toml_up[d0: str] return[str] {
    mut d = d0;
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

func toml_for[file: str] return[str] {
    expr t = toml_up[abs_dir[file]];
    if[t.len > 0] {
        return t;
    };
    if[G_root.len > 0] {
        expr r = cat[[G_root, "/SIGMA.toml"]];
        if[stat::is_file[r]] {
            return r;
        };
        return "";
    };
    return toml_up[abs_dir["./x"]];
}

// the line of `key =` in section [sect] of the text (1 when not found)
func key_line[text: str, sect: str, key: str] return[i64] {
    mut line: i64 = 1;
    mut cur       = "";
    mut at: i64   = 0;
    expr n        = text.len as i64;
    limit[at < n] {
        mut e: i64 = at;
        limit[e < n && text[e] != 10 as u8][e += 1] {};
        mut a: i64 = at;
        limit[a < e && (text[a] == 32 as u8 || text[a] == 9 as u8)][a += 1] {};
        expr l = text[a until e] as str;
        if[l.len > 2 && l[0] == 91 as u8] {
            mut r: i64 = 1;
            limit[r < l.len as i64 && l[r] != 93 as u8][r += 1] {};
            set cur = l[1 until r] as str;
        } elif[strings::equal[cur, sect] && l.len > key.len && strings::starts_with[l, key]] {
            expr c = l[key.len];
            if[c == 32 as u8 || c == 61 as u8 || c == 9 as u8] {
                return line;
            };
        };
        set at = e + 1;
        set line += 1;
    };
    return 1;
}

func key_path[sect: str, key: str] return[str] {
    if[sect.len == 0] {
        return cat[[key]];
    };
    return cat[[sect, ".", key]];
}

func config_error[toml_path: str, text: str, sect: str, key: str, what: str] {
    mut r = zork::error["D047", cat[["Invalid ", path::basename[toml_path], ": ", key_path[sect, key], " ", what]]];
    r.banner["Driver"];
    r.at[toml_path, key_line[text, sect, key], 1];
    zork::report[r];
    set G_config_bad = true;
}

// v in decimal (v >= 0; TOML settings are counts)
func decimal[v0: i64] return[str] {
    mut buf: array[u8, 24];
    mut n: i64 = 24;
    mut v      = v0;
    if[v < 0] {
        set v = 0;
    };
    limit {
        set n -= 1;
        set buf[n] = (48 + v % 10) as u8;
        set v      = v / 10;
        if[v == 0] {
            break;
        };
    };
    return cat[[buf[n until 24] as str]];
}

func is_group[table: vector[str], name: str] return[bool] {
    if[strings::equal[name, "all"]] {
        return true;
    };
    over[i = 0 until table.count[]] {
        if[strings::equal[field[table.get[i], 2], name]] {
            return true;
        };
    };
    return false;
}

// a TOML file's root in d (-1 when it cannot be read or does not parse; the
// compiler reports a SIGMA.toml that does not parse) and its text
store Parsed {
    root: i64;
    text: str;
}

func parse_file[d: inout doc::document, p: str] return[Parsed] {
    mut text = "";
    match file::load[p] {
        Ok[x] => { set text = cat[[x[..]]]; },
        Err[e] => { return Parsed[root = -1, text = ""]; },
    };
    match toml::parse[d, text, heap::default_allocator[]] {
        Ok[r] => { return Parsed[root = r, text = text]; },
        Err[e] => { return Parsed[root = -1, text = text]; },
    };
}

func config_sect[sect: str] return[str] {
    if[sect.len == 0] {
        return "config";
    };
    return cat[[sect, ".config"]];
}

/*
 * One table of levels (lint or group = "allow" | "warn" | "deny") and its
 * `config` table of settings: SIGMA.toml's [nit] (sect "nit") or the top
 * of a rules file (sect "").
 */
func read_levels[d: doc::document, nit: i64, t: str, text: str, sect: str, table: vector[str], flags: vector[str]] {
    // groups in the first pass, lints in the second; config once
    over[pass = 0 until 2] {
        mut c = d.first[nit];
        limit[c >= 0][c = d.next[c]] {
            expr k  = d.key_of[c];
            expr kn = doc::kind_name[d.kind[c]];
            if[strings::equal[k, "rules"] && sect.len > 0] {
                // SIGMA.toml's pointer to rules files, read by read_config
            } elif[strings::equal[k, "config"] && strings::equal[kn, "table"]] {
                if[pass == 0] {
                    read_settings[d, c, t, text, config_sect[sect], flags];
                };
            } elif[is_group[table, k] == (pass == 0)] {
                expr v = d.text_of[c];
                if[!strings::equal[kn, "string"] || !(strings::equal[v, "allow"] || strings::equal[v, "warn"] || strings::equal[v, "deny"])] {
                    config_error[t, text, sect, k, "must be \"allow\", \"warn\" or \"deny\""];
                } elif[!known[table, k]] {
                    config_error[t, text, sect, k, "names no sigc nit lint or group (sigc nit --list shows them)"];
                } else {
                    push[flags, "--nit-level"];
                    push[flags, cat[[k, "=", v]]];
                };
            };
        };
    };
}

// one rules file, a path relative to the SIGMA.toml t's directory, into flags
func read_rules[t: str, text_t: str, rel: str, table: vector[str], flags: vector[str]] {
    mut p = rel;
    if[!path::is_absolute[rel]] {
        set p = cat[[path::dirname[t], "/", rel]];
    };
    if[!stat::is_file[p]] {
        config_error[t, text_t, "nit", "rules", cat[["names '", rel, "', which is not a file"]]];
        return;
    };
    mut d     = doc::document_new[heap::default_allocator[]];
    expr pf   = parse_file[d, p];
    expr root = pf.root;
    expr text = pf.text;
    if[root < 0] {
        config_error[t, text_t, "nit", "rules", cat[["names '", rel, "', which is not valid TOML"]]];
        return;
    };
    read_levels[d, root, p, text, "", table, flags];
}

/*
 * One SIGMA.toml's nit settings as worker flags, reporting bad entries:
 * first the rules files that [nit] rules names (a path or an array of
 * paths, relative to the SIGMA.toml; without it, nit.rules beside the
 * SIGMA.toml when there is one), in order, then [nit] itself, so a later
 * setting wins.
 */
func read_config[t: str, table: vector[str]] return[vector[str]] {
    mut flags = new_list[];
    mut d     = doc::document_new[heap::default_allocator[]];
    expr pf   = parse_file[d, t];
    expr root = pf.root;
    expr text = pf.text;
    if[root < 0] {
        return flags;
    };
    expr nit       = d.get[root, "nit"];
    expr is_table  = nit >= 0 && strings::equal[doc::kind_name[d.kind[nit]], "table"];
    mut rules: i64 = -1;
    if[is_table] {
        set rules = d.get[nit, "rules"];
    };
    if[rules < 0] {
        if[stat::is_file[cat[[path::dirname[t], "/nit.rules"]]]] {
            read_rules[t, text, "nit.rules", table, flags];
        };
    } elif[strings::equal[doc::kind_name[d.kind[rules]], "string"]] {
        read_rules[t, text, cat[[d.text_of[rules]]], table, flags];
    } elif[strings::equal[doc::kind_name[d.kind[rules]], "array"]] {
        mut x = d.first[rules];
        limit[x >= 0][x = d.next[x]] {
            if[!strings::equal[doc::kind_name[d.kind[x]], "string"]] {
                config_error[t, text, "nit", "rules", "must be a path or an array of paths"];
                break;
            };
            read_rules[t, text, cat[[d.text_of[x]]], table, flags];
        };
    } else {
        config_error[t, text, "nit", "rules", "must be a path or an array of paths"];
    };
    if[is_table] {
        read_levels[d, nit, t, text, "nit", table, flags];
    };
    return flags;
}

func read_settings[d: doc::document, cfg: i64, t: str, text: str, sect: str, flags: vector[str]] {
    mut c = d.first[cfg];
    limit[c >= 0] {
        expr k  = d.key_of[c];
        expr kn = doc::kind_name[d.kind[c]];
        if[(strings::equal[k, "too-many-params"] || strings::equal[k, "cyclomatic-complexity"] || strings::equal[k, "max-nesting"]) && strings::equal[kn, "integer"]] {
            push[flags, "--nit-config"];
            push[flags, cat[[k, "=", decimal[d.as_int[c]]]]];
        } elif[strings::equal[k, "public-unsafe"] && strings::equal[kn, "array"]] {
            mut x = d.first[c];
            limit[x >= 0] {
                push[flags, "--nit-config"];
                push[flags, cat[["public-unsafe=", d.text_of[x]]]];
                set x = d.next[x];
            };
        } else {
            config_error[
                t,
                text,
                sect,
                k,
                "is not a sigc nit setting of that kind (too-many-params = N, cyclomatic-complexity = N, max-nesting = N, public-unsafe = [...])",
            ];
        };
        set c = d.next[c];
    };
}

// the worker flags for a file's SIGMA.toml (each one read once)
func config_flags[file: str, table: vector[str]] return[vector[str]] {
    expr t = toml_for[file];
    if[t.len == 0] {
        return new_list[];
    };
    mut cs = configs[];
    over[i = 0 until cs.count[]] {
        if[strings::equal[cs.get[i].path, t]] {
            return cs.get[i].flags;
        };
    };
    expr f = read_config[t, table];
    match cs.push[Config[path = t, flags = f]] {
        Ok[x] => {},
        Err[e] => {},
    };
    set G_configs[0] = cs;
    return f;
}

// lint with this program's own arguments
func run[] return[i64] {
    mut av = new_list[];
    over[i = 1 until args::count[]] {
        push[av, args::get[i]];
    };
    return lint[av];
}
