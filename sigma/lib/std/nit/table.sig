/*
 * std/nit/table — the lint table: names, codes, groups, levels, settings (book 27.13).
 *
 *   def[...]                        one lint's entry (the group files)
 *   nit_find[name]                  a lint's index, or -1
 *   nit_level[i]                    its level now: NL_ALLOW, NL_WARN or NL_DENY
 *   nit_set[name, level]            a lint's or a group's level; 0 if unknown
 *   nit_config_set["key=value"]     one [nit.config] setting
 *
 * std::nit reads the nit rules (nit.rules, or the files SIGMA.toml's [nit]
 * rules names, then [nit] itself) and passes them on as --nit-level and
 * --nit-config flags: nothing here reads a file.
 *
 * Every lint is in one group, and a group gives its lints their default level:
 *
 *   correctness  deny   code that is wrong, or does nothing useful
 *   mem          warn   memory and safety: Sigma's explicit memory, C calls and @asm
 *   perf         warn   low-level performance traps
 *   idiom        warn   code with a plainer Sigma spelling
 *   pedantic     allow  stricter rules (--pedantic turns them on)
 *   restriction  allow  rules a project opts into, such as an audit
 *
 * Levels come from, in order: the group's default, then the rules files and
 * SIGMA.toml's [nit] table (groups first, then lints), then sigc nit's flags (--pedantic,
 * -A / -W / -D in the order given, --deny-warnings), then @nit allow[...] on
 * the function and // nit:ignore[...] on the line above a report. A report
 * carries the lint's code, N001.., and its badge, nit[name]; `sigc explain
 * name` prints its card (why, a bad example, the idiomatic fix).
 *
 *   # nit.rules (in SIGMA.toml: [nit] / [nit.config])
 *   pedantic = "warn"
 *   print-pair = "deny"
 *   [config]
 *   too-many-params = 7                       (the most parameters allowed)
 *   cyclomatic-complexity = 25                (the most decision points)
 *   max-nesting = 5                           (the deepest blocks may nest in a body)
 *   public-unsafe = ["std/fs/file read_raw"]  (public unsafe functions allowed)
 */

use[byte_of, cstr_addr, cstr_at, cstr_eq, fe_alloc, vec_at, vec_len, vec_new, vec_push from std::nit::raw];

const NG_CORRECTNESS: i64 = 0;
const NG_MEM: i64         = 1;
const NG_PERF: i64        = 2;
const NG_IDIOM: i64       = 3;
const NG_PEDANTIC: i64    = 4;
const NG_RESTRICTION: i64 = 5;
const NG_COUNT: i64       = 6;
const NL_ALLOW: i64       = 0;
const NL_WARN: i64        = 1;
const NL_DENY: i64        = 2;
const NIT_MAX: i64        = 64;

mut G_nn: i64     = 0;
mut G_lname: i64  = 0; // C strings
mut G_lcode: i64  = 0; // C strings: N001..
mut G_lgroup: i64 = 0;
mut G_llevel: i64 = 0;
mut G_ldesc: i64  = 0;
mut G_lwhy: i64   = 0;
mut G_lfix: i64   = 0;
mut G_lbad: i64   = 0;
mut G_lgood: i64  = 0;
mut G_gnames: i64 = 0;
// settings ([nit.config])
mut G_max_params: i64   = 7;
mut G_max_nesting: i64  = 5;
mut G_max_cc: i64       = 25;
mut G_unsafe_allow: i64 = 0; // vector of C strings "module/path name"

export func nl_at[t: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[t +% i *% 8, rawptr], i64];
    };
}

export func nl_put[t: i64, i: i64, v_text: cstr] {
    expr v = cstr_addr[v_text];
    @unsafe {
        set deref[bitcast[t +% i *% 8, rawptr], i64] = v;
    };
}

export func def[
    name_text: cstr,
    code_text: cstr,
    group: i64,
    desc_text: cstr,
    why_text: cstr,
    fix_text: cstr,
    bad_text: cstr,
    good_text: cstr,
] {
    expr why: cstr = why_text;
    expr fix: cstr = fix_text;
    expr bad: cstr = bad_text;
    // a lint's slot is its code's number less one (N001 is 0), so the
    // group files can define their lints in any order
    expr c     = cstr_addr[code_text];
    mut i: i64 = 0;
    mut q: i64 = 1;
    limit[byte_of[c +% q] >= 48 && byte_of[c +% q] <= 57][q +%= 1] {
        set i = i *% 10 +% byte_of[c +% q] -% 48;
    };
    set i -= 1;
    nl_put[G_lwhy, i, why];
    nl_put[G_lfix, i, fix];
    nl_put[G_lbad, i, bad];
    nl_put[G_lgood, i, good_text];
    nl_put[G_lname, i, name_text];
    nl_put[G_lcode, i, code_text];
    nl_put[G_lgroup, i, cstr_at[group]];
    nl_put[G_ldesc, i, desc_text];
    nl_put[G_llevel, i, cstr_at[group_default[group]]];
    if[i +% 1 > G_nn] {
        set G_nn = i +% 1;
    };
}

export func group_default[g: i64] return[i64] {
    if[g == NG_CORRECTNESS] {
        return NL_DENY;
    };
    if[g == NG_PEDANTIC || g == NG_RESTRICTION] {
        return NL_ALLOW;
    };
    return NL_WARN;
}

export func nit_count[] return[i64] {
    return G_nn;
}

export func nit_name[i: i64] return[cstr] {
    return cstr_at[nl_at[G_lname, i]];
}

export func nit_code[i: i64] return[i64] {
    return nl_at[G_lcode, i];
}

export func nit_desc[i: i64] return[cstr] {
    return cstr_at[nl_at[G_ldesc, i]];
}

export func nit_group_name[i: i64] return[cstr] {
    return cstr_at[nl_at[G_gnames, nl_at[G_lgroup, i]]];
}

export func nit_level[i: i64] return[i64] {
    return nl_at[G_llevel, i];
}

export func nit_max_params[] return[i64] {
    return G_max_params;
}

export func nit_max_nesting[] return[i64] {
    return G_max_nesting;
}

export func nit_max_cc[] return[i64] {
    return G_max_cc;
}

export func nit_unsafe_allowed[entry: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < vec_len[G_unsafe_allow]][i +%= 1] {
        if[cstr_eq[vec_at[G_unsafe_allow, i], cstr_at[entry]] == 1] {
            return 1;
        };
    };
    return 0;
}

export func nit_unsafe_count[] return[i64] {
    return vec_len[G_unsafe_allow];
}

export func nit_unsafe_entry[i: i64] return[i64] {
    return vec_at[G_unsafe_allow, i];
}

export func nit_find[name: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < G_nn][i +%= 1] {
        if[cstr_eq[nl_at[G_lname, i], cstr_at[name]] == 1] {
            return i;
        };
    };
    return 0 -% 1;
}

// "allow" / "warn" / "deny" as NL_*, or -1
export func nit_level_of[s: i64] return[i64] {
    if[cstr_eq[s, "allow"] == 1] {
        return NL_ALLOW;
    };
    if[cstr_eq[s, "warn"] == 1] {
        return NL_WARN;
    };
    if[cstr_eq[s, "deny"] == 1] {
        return NL_DENY;
    };
    return 0 -% 1;
}

// set a lint's level, or every lint's in a group ("all" for every lint);
// 0 when name names neither
export func nit_set[name: i64, level: i64] return[i64] {
    expr i = nit_find[name];
    if[i >= 0] {
        nl_put[G_llevel, i, cstr_at[level]];
        return 1;
    };
    mut g: i64   = 0;
    mut hit: i64 = 0;
    limit[g < NG_COUNT][g +%= 1] {
        if[cstr_eq[nl_at[G_gnames, g], cstr_at[name]] == 1 || cstr_eq[name, "all"] == 1] {
            mut k: i64 = 0;
            limit[k < G_nn][k +%= 1] {
                if[nl_at[G_lgroup, k] == g] {
                    nl_put[G_llevel, k, cstr_at[level]];
                };
            };
            set hit = 1;
        };
    };
    return hit;
}

// a lint by name (redundant-bool) or by code (N008), or -1
export func nit_lookup[s: i64] return[i64] {
    expr i = nit_find[s];
    if[i >= 0] {
        return i;
    };
    mut k: i64 = 0;
    limit[k < G_nn][k +%= 1] {
        if[cstr_eq[nl_at[G_lcode, k], cstr_at[s]] == 1] {
            return k;
        };
    };
    return 0 -% 1;
}

// allocate the table and name the groups (nit_init, lints.sig)
export func nit_alloc[] {
    set G_lname        = fe_alloc[NIT_MAX *% 8];
    set G_lcode        = fe_alloc[NIT_MAX *% 8];
    set G_lgroup       = fe_alloc[NIT_MAX *% 8];
    set G_llevel       = fe_alloc[NIT_MAX *% 8];
    set G_ldesc        = fe_alloc[NIT_MAX *% 8];
    set G_lwhy         = fe_alloc[NIT_MAX *% 8];
    set G_lfix         = fe_alloc[NIT_MAX *% 8];
    set G_lbad         = fe_alloc[NIT_MAX *% 8];
    set G_lgood        = fe_alloc[NIT_MAX *% 8];
    set G_gnames       = fe_alloc[NG_COUNT *% 8];
    set G_unsafe_allow = vec_new[];
    nl_put[G_gnames, 0, "correctness"];
    nl_put[G_gnames, 1, "mem"];
    nl_put[G_gnames, 2, "perf"];
    nl_put[G_gnames, 3, "idiom"];
    nl_put[G_gnames, 4, "pedantic"];
    nl_put[G_gnames, 5, "restriction"];
}

// a lint's card fields
export func nit_why[i: i64] return[i64] {
    return nl_at[G_lwhy, i];
}

export func nit_bad[i: i64] return[i64] {
    return nl_at[G_lbad, i];
}

export func nit_good[i: i64] return[i64] {
    return nl_at[G_lgood, i];
}

export func nit_group[i: i64] return[i64] {
    return nl_at[G_lgroup, i];
}

// one [nit.config] setting
export func nit_setting[which: i64, v: i64] {
    if[which == 0] {
        set G_max_params = v;
    } elif[which == 1] {
        set G_max_nesting = v;
    } elif[which == 2] {
        set G_max_cc = v;
    } else {
        vec_push[G_unsafe_allow, cstr_at[v]];
    };
}
