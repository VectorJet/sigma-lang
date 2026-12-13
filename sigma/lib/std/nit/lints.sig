/*
 * std/nit/lints — the lints' registry. nit_init fills the table (table.sig)
 * from the group files (correctness, mem, perf, idiom, pedantic,
 * restriction: one file each); the checks are check.sig's walk. Also here:
 * [nit.config] settings from the driver, `sigc explain NAME` cards, and the
 * TSV list std::nit reads.
 */

use[buf_byte, buf_cstr, buf_new, byte_of, cstr_at, mem_eq, out_buf from std::nit::raw];
use[
    group_default,
    nit_alloc,
    nit_bad,
    nit_code,
    nit_count,
    nit_desc,
    nit_good,
    nit_group,
    nit_group_name,
    nit_level,
    nit_lookup,
    nit_name,
    nit_setting,
    nit_why,
    from std::nit::table
];
use[correctness_lints from std::nit::correctness];
use[mem_lints from std::nit::mem];
use[perf_lints from std::nit::perf];
use[idiom_lints from std::nit::idiom];
use[pedantic_lints from std::nit::pedantic];
use[restriction_lints from std::nit::restriction];

const NL_DENY: i64 = 2;
const NL_WARN: i64 = 1;

mut G_inited: i64 = 0;

// fill the table from the group files (once)
export func nit_init[] {
    if[G_inited == 1] {
        return;
    };
    set G_inited = 1;
    nit_alloc[];
    correctness_lints[];
    mem_lints[];
    perf_lints[];
    idiom_lints[];
    pedantic_lints[];
    restriction_lints[];
}

// one [nit.config] setting, "key=value", as std::nit passes it from
// SIGMA.toml (public-unsafe comes once per entry)
export func nit_config_set[arg: i64] {
    nit_init[];
    mut eq: i64 = 0;
    limit[byte_of[arg +% eq] != 0 && byte_of[arg +% eq] != 61][eq +%= 1] {};
    if[byte_of[arg +% eq] != 61] {
        return;
    };
    expr v = arg +% eq +% 1;
    if[eq == 13 && mem_eq[arg, 13, "public-unsafe", 13] == 1] {
        nit_setting[3, v];
        return;
    };
    mut nv: i64 = 0;
    mut q: i64  = v;
    limit[byte_of[q] >= 48 && byte_of[q] <= 57][q +%= 1] {
        set nv = nv *% 10 +% byte_of[q] -% 48;
    };
    if[eq == 15 && mem_eq[arg, 15, "too-many-params", 15] == 1] {
        nit_setting[0, nv];
    } elif[eq == 11 && mem_eq[arg, 11, "max-nesting", 11] == 1] {
        nit_setting[1, nv];
    } elif[eq == 21 && mem_eq[arg, 21, "cyclomatic-complexity", 21] == 1] {
        nit_setting[2, nv];
    };
}

func card_block[b: i64, title_text: cstr, text: i64] {
    buf_cstr[b, title_text];
    buf_cstr[b, "\n    "];
    mut p: i64 = text;
    limit[byte_of[p] != 0][p +%= 1] {
        buf_byte[b, byte_of[p]];
        if[byte_of[p] == 10] {
            buf_cstr[b, "    "];
        };
    };
    buf_cstr[b, "\n\n"];
}

// sigc explain NAME: a lint's card; 0 when NAME is no lint (name or code)
export func nit_explain[s: i64] return[i64] {
    nit_init[];
    expr i = nit_lookup[s];
    if[i < 0] {
        return 0;
    };
    expr b = buf_new[2048];
    buf_cstr[b, "nit["];
    buf_cstr[b, nit_name[i]];
    buf_cstr[b, "]  "];
    buf_cstr[b, cstr_at[nit_code[i]]];
    buf_cstr[b, "  "];
    buf_cstr[b, nit_group_name[i]];
    buf_cstr[b, ", "];
    if[group_default[nit_group[i]] == NL_DENY] {
        buf_cstr[b, "deny"];
    } elif[group_default[nit_group[i]] == NL_WARN] {
        buf_cstr[b, "warn"];
    } else {
        buf_cstr[b, "off"];
    };
    buf_cstr[b, " by default\n\n"];
    buf_cstr[b, nit_desc[i]];
    buf_cstr[b, ".\n\n"];
    card_block[b, "Why it is bad", nit_why[i]];
    card_block[b, "Bad", nit_bad[i]];
    card_block[b, "Idiomatic Sigma", nit_good[i]];
    buf_cstr[b, "Off for one line: // nit:ignore["];
    buf_cstr[b, nit_name[i]];
    buf_cstr[b, "] <reason> above it. Off for a project: "];
    buf_cstr[b, nit_name[i]];
    buf_cstr[b, " = \"allow\" in nit.rules (or SIGMA.toml's [nit]). Book 27.13.\n"];
    out_buf[1, b];
    return 1;
}

// sigc --nit-list: one line per lint, CODE \t name \t group \t level \t text,
// for std::nit (its --list and its check of -A/-W/-D names)
export func nit_list_tsv[] return[i64] {
    nit_init[];
    expr b     = buf_new[4096];
    mut i: i64 = 0;
    limit[i < nit_count[]][i +%= 1] {
        buf_cstr[b, cstr_at[nit_code[i]]];
        buf_byte[b, 9];
        buf_cstr[b, nit_name[i]];
        buf_byte[b, 9];
        buf_cstr[b, nit_group_name[i]];
        buf_byte[b, 9];
        if[nit_level[i] == 0] {
            buf_cstr[b, "allow"];
        } elif[nit_level[i] == 1] {
            buf_cstr[b, "warn"];
        } else {
            buf_cstr[b, "deny"];
        };
        buf_byte[b, 9];
        buf_cstr[b, nit_desc[i]];
        buf_byte[b, 10];
    };
    out_buf[1, b];
    return 0;
}
