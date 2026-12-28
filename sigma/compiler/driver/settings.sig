/*
 * driver/settings — the settings SIGMA.toml carries beyond its mode and
 * target (book 24.2): [build], [checks], [comptime], [zork], [profile.NAME].
 *
 * A setting is a default for a command-line option, so it becomes that
 * option: settings_words gives the words the root module's SIGMA.toml stands
 * for, less those the command line decides itself. The driver applies them
 * and forwards them to every module compile as it does the typed ones, so
 * they are in each module's cache key and hold for the whole program.
 *
 * A nested SIGMA.toml (a vendored package) cannot relax a check of the
 * program; settings_nested gives what it may do, tighten one for its modules.
 */

use[PH_DRIVER from defs];
use[
    buf_byte,
    buf_cstr_copy,
    buf_new,
    byte_at,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_cstr_of,
    mem_eq,
    from rt
];
use[cat2, cat3, starts_with, vec_at, vec_len, vec_new, vec_push from util];
use[cli_argv_at, cli_parse_uint from sigma::compiler::cli::args];
use[
    module_toml,
    opt_flag,
    path_join,
    toml_dir,
    toml_entry_key,
    toml_entry_kind,
    toml_entry_next,
    toml_entry_pos,
    toml_entry_text,
    toml_first,
    toml_get,
    toml_kind_error,
    toml_list,
    toml_sid,
    toml_str,
    toml_value_error,
    from sigma::compiler::driver::toml
];
use[name_one_edit from sigma::compiler::infrastructure::types::scope];
use[zork_reason, zork_suggestion, zork_symbol, zork_what from sigma::zork::context];
use[zork_report from sigma::zork::zork];

const SETTING_UNSET: i64 = -1;

mut G_set_root: i64     = 0; // the SIGMA.toml settings_words read, or 0
mut G_set_bounds: i64   = 0; // 1: it, not the command line, turned bounds checks off
mut G_set_contract: i64 = 0; // 1: the same for contract checks
mut G_set_ptrs: i64     = 0; // 1: it turned unsafe pointers on
mut G_set_union: i64    = 0; // 1: it turned unsafe union casts on
mut G_set_deny: i64     = 0; // 1: the command line decided deny-unchecked
mut G_set_seen: i64     = 0; // the SIGMA.toml files already checked for unknown keys

// ── the keys ────────────────────────────────────────────────────────────

/*
 * the keys the toolchain reads, one word each, by table. [nit] is not here:
 * its keys are lint names, which sigc nit checks. name_at walks the words
 */
func known_keys[i: i64] return[cstr] {
    if[i == 0] { return "sigma.mode sigma.target"; };
    if[i == 1] { return "build.mode build.target build.optimize build.debug build.jobs build.linker build.lib_dirs build.libs build.link build.libc build.runtime build.cache.gc build.cache.gc_interval build.cache.max_age_days build.cache.max_generations build.cache.max_size"; };
    if[i == 2] { return "checks.bounds checks.contracts checks.deny_unchecked checks.report checks.unsafe_pointers checks.unsafe_union_cast"; };
    if[i == 3] { return "comptime.max_ops comptime.max_depth"; };
    if[i == 4] { return "zork.prose zork.max_errors zork.traces zork.format"; };
    if[i == 5] { return "fmt.rules fmt.config.ignore"; };
    if[i == 6] { return "profile.debug.optimize profile.debug.debug profile.release.optimize profile.release.debug profile.size.optimize profile.size.debug profile.profile.optimize profile.profile.debug"; };
    return "";
}

const KEY_TABLES: i64 = 7;

// the top-level tables of those keys
func owned_tables[] return[cstr] {
    return "sigma build checks comptime zork profile fmt";
}

// the word of text at byte at_, as a C string, or 0 at the end
func name_at[text: cstr, at_: i64] return[i64] {
    expr t     = cstr_addr[text];
    mut n: i64 = 0;
    limit[byte_at[t, at_ +% n] != 0 && byte_at[t, at_ +% n] != ' ' as i64][n +%= 1] {};
    if[n == 0] {
        return 0;
    };
    return fe_cstr_of[t +% at_, n];
}

// the byte after the word w at at_: the next word's, or the end's
func name_next[text: cstr, at_: i64, w: i64] return[i64] {
    expr z = at_ +% cstr_len[cstr_at[w]];
    if[byte_at[cstr_addr[text], z] == 0] {
        return z;
    };
    return z +% 1;
}

// the length of a key's first component
func head_len[key: i64] return[i64] {
    mut n: i64 = 0;
    limit[byte_at[key, n] != 0 && byte_at[key, n] != '.' as i64][n +%= 1] {};
    return n;
}

// is key a known one (exact 1), or the known key one edit from it (exact 0)?
// the known key's text, or 0
func key_find[key: i64, exact: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < KEY_TABLES][i +%= 1] {
        expr keys  = known_keys[i];
        mut p: i64 = 0;
        mut w: i64 = name_at[keys, 0];
        limit[w != 0] {
            if[exact == 1 && cstr_eq[key, cstr_at[w]] == 1] {
                return w;
            };
            if[exact == 0 && name_one_edit[key, cstr_len[cstr_at[key]], w, cstr_len[cstr_at[w]]] == 1] {
                return w;
            };
            set p = name_next[keys, p, w];
            set w = name_at[keys, p];
        };
    };
    return 0;
}

/*
 * the table the toolchain owns that key is in, or one a single edit away
 * ([check] for [checks]). A short name is not compared: [git] is a project's
 * own table, not [nit]. 0: the project's own; 1: owned; else the name meant.
 */
func table_of[key: i64] return[i64] {
    expr n        = head_len[key];
    mut near: i64 = 0;
    mut p: i64    = 0;
    mut w: i64    = name_at[owned_tables[], 0];
    limit[w != 0] {
        expr m = cstr_len[cstr_at[w]];
        if[mem_eq[key, n, cstr_at[w], m] == 1] {
            return 1;
        };
        if[near == 0 && m >= 5 && name_one_edit[key, n, w, m] == 1] {
            set near = w;
        };
        set p = name_next[owned_tables[], p, w];
        set w = name_at[owned_tables[], p];
    };
    return near;
}

/*
 * D055 for each key of t the toolchain would silently ignore, once per file.
 * Only once every module is loaded: a report registers the file as a source,
 * and a module's id is its source id
 */
export func settings_check[t: i64] {
    if[t == 0] {
        return;
    };
    if[G_set_seen == 0] {
        set G_set_seen = vec_new[];
    };
    if[seen_has[t] == 1] {
        return;
    };
    vec_push[G_set_seen, cstr_at[t]];
    mut e: i64 = toml_first[t];
    limit[e != 0][e = toml_entry_next[e]] {
        expr key = toml_entry_key[e];
        expr tb  = table_of[key];
        if[tb != 0 && key_find[key, 1] == 0] {
            mut near: i64 = key_find[key, 0];
            if[tb != 1 && near == 0] {
                set near = tb;
            };
            zork_what["SIGMA.toml"];
            zork_reason["toml-unknown"];
            zork_symbol[cstr_at[key], cstr_len[cstr_at[key]]];
            if[near != 0] {
                zork_suggestion[near, cstr_len[cstr_at[near]]];
            };
            zork_report[
                PH_DRIVER,
                "D055",
                cat3["Unknown SIGMA.toml setting '", cstr_at[key], "': it has no effect"],
                toml_sid[t],
                toml_entry_pos[e],
            ];
        };
    };
}

func seen_has[t: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < vec_len[G_set_seen]][i +%= 1] {
        if[vec_at[G_set_seen, i] == t] {
            return 1;
        };
    };
    return 0;
}

// ── typed reads ─────────────────────────────────────────────────────────

// a true/false setting: 1, 0, or SETTING_UNSET (also after a D047)
func set_flag[t: i64, key: cstr] return[i64] {
    expr e = toml_get[t, key];
    if[e == 0] {
        return SETTING_UNSET;
    };
    if[toml_entry_kind[e] != 2] {
        toml_kind_error[t, e, "true or false"];
        return SETTING_UNSET;
    };
    return cstr_eq[toml_entry_text[e], "true"];
}

// a whole-number setting of at least min_, or SETTING_UNSET
func set_count[t: i64, key: cstr, min_: i64] return[i64] {
    expr e = toml_get[t, key];
    if[e == 0] {
        return SETTING_UNSET;
    };
    mut v: i64 = SETTING_UNSET;
    if[toml_entry_kind[e] == 3] {
        // TOML's digit separators: 1_000_000
        expr b     = buf_new[24];
        expr s     = toml_entry_text[e];
        mut i: i64 = 0;
        limit[byte_at[s, i] != 0][i +%= 1] {
            if[byte_at[s, i] != '_' as i64] {
                buf_byte[b, byte_at[s, i]];
            };
        };
        set v = cli_parse_uint[buf_cstr_copy[b], 1];
    };
    if[v < min_] {
        if[min_ > 0] {
            toml_kind_error[t, e, "a whole number of at least 1"];
        } else {
            toml_kind_error[t, e, "a whole number"];
        };
        return SETTING_UNSET;
    };
    return v;
}

// a string setting that is one of a, b or c (c may be ""), or 0
func set_choice[t: i64, key: cstr, a: cstr, b: cstr, c: cstr, allowed: cstr] return[i64] {
    expr v = toml_str[t, key];
    if[v == 0] {
        return 0;
    };
    if[cstr_eq[v, a] == 1 || cstr_eq[v, b] == 1 || cstr_eq[v, c] == 1] {
        return v;
    };
    toml_value_error[t, toml_get[t, key], allowed];
    return 0;
}

// [build] jobs, or 0
export func settings_jobs[t: i64] return[i64] {
    expr n = set_count[t, "build.jobs", 1];
    if[n == SETTING_UNSET] {
        return 0;
    };
    return n;
}

// ── the command line ────────────────────────────────────────────────────

// is the option on the command line?
func has_word[argc: i64, argv: i64, wanted: cstr] return[i64] {
    mut k: i64 = 1;
    limit[k < argc][k +%= 1] {
        if[cstr_eq[cstr_addr[cli_argv_at[argv, k]], wanted] == 1] {
            return 1;
        };
    };
    return 0;
}

// does a -C or -Z on the command line decide the option named stem?
func has_check[argc: i64, argv: i64, stem: cstr] return[i64] {
    mut k: i64 = 2;
    limit[k < argc][k +%= 1] {
        expr p = cstr_addr[cli_argv_at[argv, k -% 1]];
        if[(cstr_eq[p, "-C"] == 1 || cstr_eq[p, "-Z"] == 1) && starts_with[cstr_addr[cli_argv_at[argv, k]], stem] == 1] {
            return 1;
        };
    };
    return 0;
}

func push2[out: i64, a: cstr, b: cstr] {
    vec_push[out, a];
    vec_push[out, b];
}

// ── the words ───────────────────────────────────────────────────────────

// [checks]: only the root SIGMA.toml's can relax a check
func words_checks[out: i64, t: i64, argc: i64, argv: i64] {
    if[set_flag[t, "checks.bounds"] == 0 && has_check[argc, argv, "bounds-check"] == 0] {
        push2[out, "-C", "bounds-check=off"];
        set G_set_bounds = 1;
    };
    if[set_flag[t, "checks.contracts"] == 0 && has_check[argc, argv, "contract-"] == 0] {
        push2[out, "-Z", "contract-off"];
        set G_set_contract = 1;
    };
    set G_set_deny = has_check[argc, argv, "deny-unchecked"];
    if[set_flag[t, "checks.deny_unchecked"] == 1 && G_set_deny == 0] {
        push2[out, "-Z", "deny-unchecked"];
    };
    if[set_flag[t, "checks.report"] == 1 && has_check[argc, argv, "report-checks"] == 0] {
        push2[out, "-Z", "report-checks"];
    };
    if[set_flag[t, "checks.unsafe_pointers"] == 1 && has_check[argc, argv, "unsafe-pointers"] == 0] {
        push2[out, "-C", "unsafe-pointers"];
        set G_set_ptrs = 1;
    };
    if[set_flag[t, "checks.unsafe_union_cast"] == 1 && has_check[argc, argv, "unsafe-union-cast"] == 0] {
        push2[out, "-C", "unsafe-union-cast"];
        set G_set_union = 1;
    };
}

// -Z STEM=N for a count
func word_count[out: i64, t: i64, argc: i64, argv: i64, key: cstr, stem: cstr, min_: i64] {
    expr n = set_count[t, key, min_];
    if[n != SETTING_UNSET && has_check[argc, argv, stem] == 0] {
        push2[out, "-Z", cat2[stem, count_text[n]]];
    };
}

func count_text[n: i64] return[cstr] {
    expr b     = buf_new[24];
    mut d: i64 = 1;
    limit[n / d >= 10][d *%= 10] {};
    limit[d > 0][d = d / 10] {
        buf_byte[b, 48 +% (n / d) % 10];
    };
    return cstr_at[buf_cstr_copy[b]];
}

func words_reports[out: i64, t: i64, argc: i64, argv: i64] {
    word_count[out, t, argc, argv, "comptime.max_ops", "cte-ops=", 1];
    word_count[out, t, argc, argv, "comptime.max_depth", "cte-depth=", 1];
    word_count[out, t, argc, argv, "zork.max_errors", "zork-max-errors=", 0];
    if[set_flag[t, "zork.traces"] == 0 && has_check[argc, argv, "zork-traces="] == 0] {
        push2[out, "-Z", "zork-traces=off"];
    };
    expr f = set_choice[t, "zork.format", "text", "json", "", "\"text\" or \"json\""];
    if[f != 0 && has_check[argc, argv, "zork-format="] == 0] {
        push2[out, "-Z", cat2["zork-format=", cstr_at[f]]];
    };
}

/*
 * a compile whose link is stated elsewhere: a build.sig target, a library, a
 * freestanding image. [build]'s debug, libs, link, libc and runtime are for
 * programs compiled by name
 */
func link_is_stated[argc: i64, argv: i64] return[i64] {
    return has_word[argc, argv, "--build-target"]
        | has_word[argc, argv, "--shared"]
        | has_word[argc, argv, "--pic-shared"]
        | has_word[argc, argv, "--library"]
        | has_word[argc, argv, "--freestanding"]
        | has_word[argc, argv, "--runtime"];
}

func words_link[out: i64, t: i64, argc: i64, argv: i64] {
    expr lk = set_choice[t, "build.link", "static", "dynamic", "pie", "\"static\", \"dynamic\" or \"pie\""];
    expr lc = set_flag[t, "build.libc"];
    expr rt = set_choice[t, "build.runtime", "default", "none", "", "\"default\" or \"none\""];
    expr ls = toml_list[t, "build.libs"];
    expr dg = set_flag[t, "build.debug"];
    if[link_is_stated[argc, argv] == 1] {
        return;
    };
    if[lk != 0 && cstr_eq[lk, "static"] == 0 && has_word[argc, argv, "--dynamic"] == 0 && has_word[argc, argv, "--pie"] == 0] {
        vec_push[out, cat2["--", cstr_at[lk]]];
    };
    if[lc != SETTING_UNSET && has_word[argc, argv, "--libc"] == 0 && has_word[argc, argv, "--no-libc"] == 0] {
        if[lc == 1] {
            vec_push[out, "--libc"];
        } else {
            vec_push[out, "--no-libc"];
        };
    };
    if[rt != 0 && cstr_eq[rt, "none"] == 1] {
        push2[out, "--runtime", "none"];
    };
    mut i: i64 = 0;
    limit[i < vec_len[ls]][i +%= 1] {
        push2[out, "-l", cstr_at[vec_at[ls, i]]];
    };
    if[dg == 1 && has_word[argc, argv, "-g"] == 0 && has_word[argc, argv, "--profile"] == 0] {
        vec_push[out, "-g"];
    };
}

// the option words t, the root module's SIGMA.toml, stands for; jobs_env:
// SIGMA_JOBS is set, and caps the jobs instead
export func settings_words[t: i64, argc: i64, argv: i64, jobs_env: i64] return[i64] {
    expr out       = vec_new[];
    set G_set_root = t;
    if[t == 0] {
        return out;
    };
    words_checks[out, t, argc, argv];
    words_reports[out, t, argc, argv];
    words_link[out, t, argc, argv];
    expr ld = set_choice[t, "build.linker", "sigld", "cc", "", "\"sigld\" or \"cc\""];
    if[ld != 0 && has_word[argc, argv, "--linker=sigld"] == 0 && has_word[argc, argv, "--linker=cc"] == 0] {
        vec_push[out, cat2["--linker=", cstr_at[ld]]];
    };
    expr dirs  = toml_list[t, "build.lib_dirs"];
    mut i: i64 = 0;
    limit[i < vec_len[dirs]][i +%= 1] {
        push2[out, "-L", cstr_at[path_join[toml_dir[t], vec_at[dirs, i]]]];
    };
    expr n = settings_jobs[t];
    if[n > 0 && jobs_env == 0 && has_word[argc, argv, "-j"] == 0] {
        push2[out, "-j", count_text[n]];
    };
    return out;
}

/*
 * the words the module at path is compiled with after the program's own: a
 * nested SIGMA.toml's [checks] that are stricter than the root SIGMA.toml's.
 * What the command line decided stays, and what a nested file relaxes is
 * ignored.
 */
export func settings_nested[path: i64] return[i64] {
    expr out = vec_new[];
    if[G_set_root == 0] {
        return out;
    };
    expr t = module_toml[path];
    if[t == 0 || t == G_set_root] {
        return out;
    };
    settings_check[t];
    if[G_set_bounds == 1 && set_flag[t, "checks.bounds"] == 1] {
        push2[out, "-C", "bounds-check=on"];
    };
    if[G_set_contract == 1 && set_flag[t, "checks.contracts"] == 1] {
        push2[out, "-Z", "contract-on"];
    };
    if[G_set_deny == 0 && set_flag[t, "checks.deny_unchecked"] == 1] {
        push2[out, "-Z", "deny-unchecked"];
    };
    if[G_set_ptrs == 1 && set_flag[t, "checks.unsafe_pointers"] == 0] {
        push2[out, "-C", "unsafe-pointers=off"];
    };
    if[G_set_union == 1 && set_flag[t, "checks.unsafe_union_cast"] == 0] {
        push2[out, "-C", "unsafe-union-cast=off"];
    };
    return out;
}

// ── profiles ────────────────────────────────────────────────────────────

// is name a build mode (book 24.4)?
export func profile_known[name: i64] return[i64] {
    return cstr_eq[name, "debug"] | cstr_eq[name, "release"] | cstr_eq[name, "size"] | cstr_eq[name, "profile"];
}

// the optimization flag of a profile: [profile.NAME] optimize in t, else the
// mode's own (sigil has no size level yet: -O1 is its smallest output)
export func profile_opt[t: i64, name: i64] return[i64] {
    expr key = cat3["profile.", cstr_at[name], ".optimize"];
    expr o   = toml_str[t, key];
    if[o != 0] {
        expr fl = opt_flag[o];
        if[fl != 0] {
            return fl;
        };
        toml_value_error[t, toml_get[t, key], "\"O0\", \"O1\", \"O2\" or \"Os\""];
    };
    if[cstr_eq[name, "debug"] == 1] {
        return cstr_addr["-O0"];
    };
    if[cstr_eq[name, "size"] == 1] {
        return cstr_addr["-O1"];
    };
    return cstr_addr["-O2"];
}

// 1 when a profile has debug information: [profile.NAME] debug, else the mode's own
export func profile_debug[t: i64, name: i64] return[i64] {
    expr d = set_flag[t, cat3["profile.", cstr_at[name], ".debug"]];
    if[d != SETTING_UNSET] {
        return d;
    };
    return cstr_eq[name, "debug"] | cstr_eq[name, "profile"];
}
