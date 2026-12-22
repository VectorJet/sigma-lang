/*
 * compiler/cli/explain.sig — `sig explain`: Zork explains a diagnostic code,
 * a lint, a language concept, a declaration or a whole file.
 *
 *   sig explain S009                       a diagnostic code's card
 *   sig explain S009 --about src/a.sig:12  that report of that file, at length
 *   sig explain missing-docs               a lint's card (std::nit)
 *   sig explain provenance                 a concept, from the book
 *   sig explain --concepts                 every concept
 *   sig explain src/ring.sig               a file: its header and declarations
 *   sig explain src/ring.sig::Ring         one declaration
 *   sig explain src/ring.sig::Ring::push   an op of a store
 *   sig explain std::uuid::v7              a std module (or one of its names)
 *   sig explain 'pure func f[x: i64] return[i64]'
 *                                          a declaration written inline
 *
 *   sig explain --realise SPEC...          sentence specs through the clause
 *                                          realiser (zork/nlg/spec; a test hook)
 *
 * --md writes Markdown instead of terminal text; --all keeps a file's
 * private declarations too. --facts FILE is the record stream `sig doc`
 * (std::doc) builds pages from:
 *
 *   file PATH            then, per header line:  mdoc TEXT
 *   item KIND NAME LINE VISIBILITY               (KIND func op store const
 *   sig SIGNATURE                                 type expr errset; an op's
 *   doc TEXT             (per line)               NAME is Store.op)
 *   say PARAGRAPH        (Zork's English)
 *   see CONCEPT,CONCEPT
 *   end
 *
 * A file is only parsed, never checked: an explanation is about what is
 * written, so a file that does not type-check still explains.
 */

use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    err_cstr,
    fe_alloc,
    mem_eq,
    out_buf,
    path_exists,
    range_is,
    read_file,
    from rt
];
use[N_OPDECL, N_STORE from syntax];
use[node_a, node_b, node_c, node_kind, node_next, node_pos from node];
use[vec_new, vec_push from util];
use[zork_add_source, zork_shown_path from sigma::zork::sources];
use[zork_error_count from sigma::zork::zork];
use[zork_explain_card from sigma::zork::render];
use[zs_paragraph from sigma::zork::nlg::spec];
use[lex_count, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[parse_program from sigma::compiler::infrastructure::parser::program];
use[cli_argv_at from sigma::compiler::cli::args];
use[cli_usage from sigma::compiler::cli::help];
use[sd_cli from sigma::compiler::cli::decl];
use[program_items from sigma::compiler::features::declarations::ast];
use[drv_libdir, drv_run, gget_G_self from sigma::compiler::driver::driver];
use[harness_run from sigma::compiler::features::build::runner];
use[
    zd_concept_find,
    zd_concept_list,
    zd_concept_near,
    zd_concept_render,
    zd_md,
    zd_set_md,
    zd_wrap,
    from sigma::zork::doc::concepts
];
use[
    zx_concepts,
    zx_describe,
    zx_hidden,
    zx_kind_word,
    zx_set_store,
    zx_signature,
    zx_visibility,
    from sigma::zork::doc::describe
];
use[zx_doc, zx_module_doc from sigma::zork::doc::comments];
use[zx_module_summary from sigma::zork::doc::summary];

mut G_all: i64 = 0; // --all: private declarations too

func rd[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

func out[b: i64] {
    out_buf[1, b];
}

// ── a parsed file ───────────────────────────────────────────────────────

mut G_text: i64 = 0; // the file's text (address) and length
mut G_tlen: i64 = 0;

// the top-level items of the file at path, or 0 (G_bad set when it did
// not read or parse: an error printed)
mut G_bad: i64 = 0;

func parse_file[path: i64] return[i64] {
    set G_bad = 0;
    expr fb   = read_file[path];
    if[fb == 0] {
        err_cstr["sig explain: cannot read "];
        err_cstr[cstr_at[path]];
        err_cstr["\n"];
        set G_bad = 1;
        return 0;
    };
    set G_text = buf_data[fb];
    set G_tlen = buf_len[fb];
    expr e0    = zork_error_count[];
    expr sid   = zork_add_source[cstr_at[path], G_text, G_tlen];
    expr toks  = lex_source[sid, G_text, G_tlen];
    expr prog  = parse_program[toks, lex_count[], sid, 0];
    if[zork_error_count[] > e0] {
        set G_bad = 1;
        return 0;
    };
    return program_items[prog];
}

func line_of[n: i64] return[i64] {
    return node_pos[n] >> 24;
}

// is item n shown (a declaration, and not private unless --all)?
func shown[n: i64] return[i64] {
    if[zx_kind_word[n] == null] {
        return 0;
    };
    if[G_all == 0 && cstr_eq[cstr_addr[zx_visibility[n]], "private"] == 1] {
        return 0;
    };
    return 1;
}

// ── one declaration, for people ─────────────────────────────────────────

// the see-also line from the concepts list cb (comma-separated)
func see_line[b: i64, cb: i64] {
    if[buf_len[cb] == 0] {
        return;
    };
    buf_byte[b, 10];
    if[zd_md[] == 1] {
        buf_cstr[b, "See also: "];
    } else {
        buf_cstr[b, "  See also: "];
    };
    expr p     = buf_data[cb];
    expr n     = buf_len[cb];
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i <= n][i +%= 1] {
        if[i == n || byte_of[p +% i] == 44] {
            if[s > 0] {
                buf_cstr[b, ", "];
            };
            if[zd_md[] == 1] {
                buf_byte[b, 96];
            };
            buf_mem[b, p +% s, i -% s];
            if[zd_md[] == 1] {
                buf_byte[b, 96];
            };
            set s = i +% 1;
        };
    };
    if[zd_md[] == 0] {
        buf_cstr[b, " (sig explain NAME)"];
    };
    buf_byte[b, 10];
}

// the name an item is shown by: Store.op for an op of store st
func item_name[b: i64, st: i64, n: i64] {
    if[st != 0] {
        buf_mem[b, node_a[st], node_b[st]];
        buf_byte[b, 46];
    };
    buf_mem[b, node_a[n], node_b[n]];
}

func explain_item[b: i64, path: i64, st: i64, n: i64] {
    expr md = zd_md[];
    expr nm = buf_new[32];
    item_name[nm, st, n];
    if[md == 1] {
        buf_cstr[b, "### `"];
        buf_mem[b, buf_data[nm], buf_len[nm]];
        buf_cstr[b, "`\n\n"];
    } else {
        buf_cstr[b, "[Zork][Explain] "];
        buf_cstr[b, zx_kind_word[n]];
        buf_byte[b, 32];
        buf_mem[b, buf_data[nm], buf_len[nm]];
        buf_cstr[b, "\n   --> "];
        buf_cstr[b, zork_shown_path[path]];
        buf_byte[b, 58];
        expr lb    = buf_new[16];
        mut l: i64 = line_of[n];
        // the line number, in decimal
        expr digits = buf_new[16];
        if[l == 0] {
            buf_byte[digits, 48];
        };
        limit[l > 0] {
            buf_byte[digits, 48 +% l % 10];
            set l = l / 10;
        };
        mut d: i64 = buf_len[digits];
        limit[d > 0] {
            set d -%= 1;
            buf_byte[lb, byte_of[buf_data[digits] +% d]];
        };
        buf_mem[b, buf_data[lb], buf_len[lb]];
        buf_byte[b, 10];
    };
    // the signature
    expr sg = buf_new[128];
    if[zx_signature[sg, n] == 1] {
        if[md == 1] {
            buf_cstr[b, "```sigma\n"];
            buf_mem[b, buf_data[sg], buf_len[sg]];
            buf_cstr[b, "\n```\n"];
        } else {
            buf_cstr[b, "\n    "];
            buf_mem[b, buf_data[sg], buf_len[sg]];
            buf_byte[b, 10];
        };
    };
    // the comment above it, as written
    expr dc = buf_new[128];
    if[G_text != 0 && zx_doc[dc, G_text, G_tlen, line_of[n]] == 1] {
        buf_byte[b, 10];
        expr p     = buf_data[dc];
        expr e     = p +% buf_len[dc];
        mut s: i64 = p;
        limit[s < e] {
            mut q: i64 = s;
            limit[q < e && byte_of[q] != 10][q +%= 1] {};
            if[md == 0] {
                buf_cstr[b, "  "];
            };
            buf_mem[b, s, q -% s];
            buf_byte[b, 10];
            set s = q +% 1;
        };
    };
    // Zork's English
    expr say = buf_new[256];
    zx_describe[say, n];
    if[buf_len[say] > 0] {
        buf_byte[b, 10];
        zd_wrap[b, buf_data[say], buf_len[say], 2 -% 2 *% md];
    };
    see_line[b, zx_concepts[]];
    buf_byte[b, 10];
}

// the ops of a store, each explained
func explain_ops[b: i64, path: i64, st: i64] {
    zx_set_store[st];
    mut m: i64 = node_c[st];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL && zx_hidden[m] == 0] {
            explain_item[b, path, st, m];
        };
        set m = node_next[m];
    };
    zx_set_store[0];
}

// a declaration's name is [p, n)? (Store.op and Store::op name an op)
func find_item[items: i64, p: i64, n: i64, st_out: i64] return[i64] {
    // Store::op or Store.op
    mut sep: i64 = 0 -% 1;
    mut sl: i64  = 0;
    mut i: i64   = 0;
    limit[i < n][i +%= 1] {
        if[byte_of[p +% i] == 46] {
            set sep = i;
            set sl  = 1;
            break;
        };
        if[i +% 1 < n && byte_of[p +% i] == 58 && byte_of[p +% i +% 1] == 58] {
            set sep = i;
            set sl  = 2;
            break;
        };
    };
    mut hn: i64 = n;
    if[sep >= 0] {
        set hn = sep;
    };
    mut it: i64 = items;
    limit[it != 0] {
        if[zx_kind_word[it] != null && node_b[it] == hn && mem_eq[node_a[it], hn, cstr_at[p], hn] == 1] {
            if[sep < 0] {
                return it;
            };
            if[node_kind[it] == N_STORE] {
                expr mp    = p +% sep +% sl;
                expr mn    = n -% sep -% sl;
                mut m: i64 = node_c[it];
                limit[m != 0] {
                    if[node_kind[m] == N_OPDECL && node_b[m] == mn && mem_eq[node_a[m], mn, cstr_at[mp], mn] == 1] {
                        @unsafe {
                            set deref[bitcast[st_out, rawptr], i64] = it;
                        };
                        return m;
                    };
                    set m = node_next[m];
                };
            };
        };
        set it = node_next[it];
    };
    return 0;
}

// the names of the shown declarations, for "did you mean" (comma list)
func names_of[b: i64, items: i64] {
    mut it: i64 = items;
    mut k: i64  = 0;
    limit[it != 0] {
        if[shown[it] == 1] {
            if[k > 0] {
                buf_cstr[b, ", "];
            };
            buf_mem[b, node_a[it], node_b[it]];
            set k +%= 1;
        };
        set it = node_next[it];
    };
}

// the module header and every shown declaration of the file
func explain_file[b: i64, path: i64, items: i64] {
    expr md = zd_md[];
    if[md == 1] {
        buf_cstr[b, "# `"];
        buf_cstr[b, cstr_at[path]];
        buf_cstr[b, "`\n\n"];
    } else {
        buf_cstr[b, "[Zork][Explain] module "];
        buf_cstr[b, zork_shown_path[path]];
        buf_byte[b, 10];
    };
    expr hd = buf_new[256];
    if[zx_module_doc[hd, G_text, G_tlen] == 1] {
        expr p     = buf_data[hd];
        expr e     = p +% buf_len[hd];
        mut s: i64 = p;
        if[md == 0] {
            buf_byte[b, 10];
        };
        limit[s < e] {
            mut q: i64 = s;
            limit[q < e && byte_of[q] != 10][q +%= 1] {};
            if[md == 0] {
                buf_cstr[b, "  "];
            };
            buf_mem[b, s, q -% s];
            buf_byte[b, 10];
            set s = q +% 1;
        };
    };
    // the summary, in prose (zork/doc/describe): the module is named by
    // its file, without the directory and the .sig
    expr pp     = cstr_addr[zork_shown_path[path]];
    mut pn: i64 = cstr_len[cstr_at[pp]];
    mut ps: i64 = pn;
    limit[ps > 0 && byte_of[pp +% ps -% 1] != 47][ps -%= 1] {};
    if[pn -% ps > 4 && range_is[pp +% pn -% 4, 4, ".sig"] == 1] {
        set pn -%= 4;
    };
    expr sm = buf_new[256];
    zx_module_summary[sm, items, G_all, pp +% ps, pn -% ps];
    buf_byte[b, 10];
    zd_wrap[b, buf_data[sm], buf_len[sm], 2 -% 2 *% md];
    buf_byte[b, 10];
    if[md == 1] {
        buf_cstr[b, "## Declarations\n\n"];
    };
    mut it: i64 = items;
    limit[it != 0] {
        if[shown[it] == 1] {
            explain_item[b, path, 0, it];
            if[node_kind[it] == N_STORE] {
                explain_ops[b, path, it];
            };
        };
        set it = node_next[it];
    };
}

// ── facts, for std::doc ─────────────────────────────────────────────────

// a record line: KEY TEXT, the text's newlines turned into repeated lines
func fact[b: i64, key_text: cstr, p: i64, n: i64] {
    mut s: i64 = p;
    expr e     = p +% n;
    limit[s <= e] {
        mut q: i64 = s;
        limit[q < e && byte_of[q] != 10][q +%= 1] {};
        buf_cstr[b, key_text];
        buf_byte[b, 32];
        buf_mem[b, s, q -% s];
        buf_byte[b, 10];
        set s = q +% 1;
        if[q == e] {
            break;
        };
    };
}

func facts_item[b: i64, st: i64, n: i64] {
    buf_cstr[b, "item "];
    buf_cstr[b, zx_kind_word[n]];
    buf_byte[b, 32];
    item_name[b, st, n];
    buf_byte[b, 32];
    expr lb    = buf_new[16];
    mut l: i64 = line_of[n];
    expr dg    = buf_new[16];
    if[l == 0] {
        buf_byte[dg, 48];
    };
    limit[l > 0] {
        buf_byte[dg, 48 +% l % 10];
        set l = l / 10;
    };
    mut d: i64 = buf_len[dg];
    limit[d > 0] {
        set d -%= 1;
        buf_byte[lb, byte_of[buf_data[dg] +% d]];
    };
    buf_mem[b, buf_data[lb], buf_len[lb]];
    buf_byte[b, 32];
    if[st != 0] {
        buf_cstr[b, zx_visibility[st]];
    } else {
        buf_cstr[b, zx_visibility[n]];
    };
    buf_byte[b, 10];
    expr sg = buf_new[128];
    if[zx_signature[sg, n] == 1] {
        fact[b, "sig", buf_data[sg], buf_len[sg]];
    };
    expr dc = buf_new[128];
    if[zx_doc[dc, G_text, G_tlen, line_of[n]] == 1] {
        fact[b, "doc", buf_data[dc], buf_len[dc]];
    };
    expr say = buf_new[256];
    zx_describe[say, n];
    if[buf_len[say] > 0] {
        fact[b, "say", buf_data[say], buf_len[say]];
    };
    expr cb = zx_concepts[];
    if[buf_len[cb] > 0] {
        fact[b, "see", buf_data[cb], buf_len[cb]];
    };
    buf_cstr[b, "end\n"];
}

func facts_file[path: i64] return[i64] {
    expr items = parse_file[path];
    if[G_bad == 1] {
        return 1;
    };
    expr b = buf_new[4096];
    buf_cstr[b, "file "];
    buf_cstr[b, cstr_at[path]];
    buf_byte[b, 10];
    expr hd = buf_new[256];
    if[zx_module_doc[hd, G_text, G_tlen] == 1] {
        fact[b, "mdoc", buf_data[hd], buf_len[hd]];
    };
    mut it: i64 = items;
    limit[it != 0] {
        if[shown[it] == 1] {
            facts_item[b, 0, it];
            if[node_kind[it] == N_STORE] {
                mut m: i64 = node_c[it];
                limit[m != 0] {
                    if[node_kind[m] == N_OPDECL && zx_hidden[m] == 0] {
                        zx_set_store[it];
                        facts_item[b, it, m];
                        zx_set_store[0];
                    };
                    set m = node_next[m];
                };
            };
        };
        set it = node_next[it];
    };
    out[b];
    return 0;
}

// ── what the argument names ─────────────────────────────────────────────

func has_byte[p: i64, c: i64] return[i64] {
    mut i: i64 = 0;
    limit[byte_of[p +% i] != 0][i +%= 1] {
        if[byte_of[p +% i] == c] {
            return 1;
        };
    };
    return 0;
}

// the offset of the last "::" in the C string p at or before `before`, or -1
func last_dcolon[p: i64, before: i64] return[i64] {
    mut i: i64 = before -% 2;
    limit[i >= 0][i -%= 1] {
        if[byte_of[p +% i] == 58 && byte_of[p +% i +% 1] == 58] {
            return i;
        };
    };
    return 0 -% 1;
}

// a std module path (std::a::b) as a file: <lib>/std/a/b.sig (a C string)
// or 0
func module_file[p: i64, n: i64] return[i64] {
    expr b = buf_new[64];
    buf_cstr[b, drv_libdir[]];
    buf_byte[b, 47];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[i +% 1 < n && byte_of[p +% i] == 58 && byte_of[p +% i +% 1] == 58] {
            buf_byte[b, 47];
            set i +%= 1;
        } else {
            buf_byte[b, byte_of[p +% i]];
        };
    };
    expr dir = buf_new[64];
    buf_mem[dir, buf_data[b], buf_len[b]];
    buf_cstr[b, ".sig"];
    buf_byte[b, 0];
    if[path_exists[buf_data[b]] == 1] {
        return buf_data[b];
    };
    // a directory package: its hub file is <dir>.sig, or its members
    return 0;
}

// a copy of [p, n) as a C string
func cstr_copy[p: i64, n: i64] return[i64] {
    expr b = buf_new[n +% 1];
    buf_mem[b, p, n];
    buf_byte[b, 0];
    return buf_data[b];
}

// explain file path, or its declaration [sp, sn) when sn > 0
func explain_path[path: i64, sp: i64, sn: i64] return[i64] {
    expr items = parse_file[path];
    if[G_bad == 1] {
        return 1;
    };
    expr b = buf_new[4096];
    if[sn == 0] {
        explain_file[b, path, items];
        out[b];
        return 0;
    };
    expr stp = fe_alloc[8];
    expr n   = find_item[items, sp, sn, stp];
    if[n == 0] {
        err_cstr["sig explain: "];
        err_cstr[cstr_at[path]];
        err_cstr[" declares no "];
        err_cstr[cstr_at[cstr_copy[sp, sn]]];
        expr nb = buf_new[256];
        names_of[nb, items];
        if[buf_len[nb] > 0] {
            buf_byte[nb, 0];
            err_cstr[" (it declares "];
            err_cstr[cstr_at[buf_data[nb]]];
            err_cstr[")"];
        };
        err_cstr["\n"];
        return 1;
    };
    expr st = rd[stp];
    zx_set_store[st];
    explain_item[b, path, st, n];
    zx_set_store[0];
    if[st == 0 && node_kind[n] == N_STORE] {
        explain_ops[b, path, n];
    };
    out[b];
    return 0;
}

// FILE.sig, FILE.sig::NAME, std::mod, std::mod::NAME: 0/1 when it was
// one (explained), -1 when what does not name a file
func try_path[what: i64] return[i64] {
    expr n = cstr_len[cstr_at[what]];
    // FILE.sig::NAME
    mut i: i64 = 0;
    limit[i +% 5 < n][i +%= 1] {
        if[range_is[what +% i, 6, ".sig::"] == 1] {
            expr path = cstr_copy[what, i +% 4];
            if[path_exists[path] == 1] {
                return explain_path[path, what +% i +% 6, n -% i -% 6];
            };
        };
    };
    if[path_exists[what] == 1] {
        return explain_path[what, 0, 0];
    };
    // std::a::b[::NAME]: the longest prefix that is a module file
    if[has_byte[what, 58] == 1] {
        mut end: i64 = n;
        limit[end > 0] {
            expr f = module_file[what, end];
            if[f != 0] {
                if[end == n] {
                    return explain_path[f, 0, 0];
                };
                return explain_path[f, what +% end +% 2, n -% end -% 2];
            };
            set end = last_dcolon[what, end];
        };
    };
    return 0 -% 1;
}

// does the text start with a declaration word (an inline declaration)?
func decl_text[p: i64] return[i64] {
    mut e: i64 = 0;
    limit[byte_of[p +% e] != 0 && byte_of[p +% e] != 32 && byte_of[p +% e] != 91][e +%= 1] {};
    expr w = p;
    return (range_is[
        w,
        e,
        "func",
    ] == 1 || range_is[w, e, "pure"] == 1 || range_is[w, e, "readonly"] == 1 || range_is[w, e, "effect"] == 1
        || range_is[w, e, "isolated"] == 1 || range_is[w, e, "export"] == 1 || range_is[w, e, "public"] == 1
        || range_is[w, e, "private"] == 1 || range_is[w, e, "store"] == 1 || range_is[w, e, "errset"] == 1
        || range_is[w, e, "pre"] == 1 || range_is[w, e, "post"] == 1 || range_is[w, e, "@profile"] == 1
        || range_is[w, e, "@unsafe"] == 1 || range_is[w, e, "pred"] == 1) as i64;
}

// an inline declaration: parsed as a file of its own (a function with no
// body gets an empty one)
func explain_text[what: i64] return[i64] {
    expr n = cstr_len[cstr_at[what]];
    expr b = buf_new[n +% 16];
    buf_mem[b, what, n];
    if[has_byte[what, 123] == 0 && has_byte[what, 59] == 0] {
        mut fn: i64 = 0;
        mut i: i64  = 0;
        limit[i +% 4 < n][i +%= 1] {
            if[range_is[what +% i, 5, "func "] == 1] {
                set fn = 1;
            };
        };
        if[fn == 1] {
            buf_cstr[b, " {}"];
        } else {
            buf_byte[b, 59];
        };
    };
    buf_byte[b, 10];
    set G_text = buf_data[b];
    set G_tlen = buf_len[b];
    expr sid   = zork_add_source["<explain>", G_text, G_tlen];
    expr toks  = lex_source[sid, G_text, G_tlen];
    expr prog  = parse_program[toks, lex_count[], sid, 0];
    if[zork_error_count[] > 0] {
        return 1;
    };
    expr ob     = buf_new[1024];
    mut it: i64 = program_items[prog];
    limit[it != 0] {
        if[zx_kind_word[it] != null] {
            expr say = buf_new[256];
            zx_describe[say, it];
            zd_wrap[ob, buf_data[say], buf_len[say], 2 -% 2 *% zd_md[]];
            see_line[ob, zx_concepts[]];
        };
        set it = node_next[it];
    };
    out[ob];
    return 0;
}

// is the argument a diagnostic code or a lint (the old `sig explain`)?
func explain_code[what: i64] return[i64] {
    mut digits: i64 = 0;
    mut q: i64      = 0;
    limit[byte_at[what, q] != 0][q +%= 1] {
        if[byte_at[what, q] >= '0' as i64 && byte_at[what, q] <= '9' as i64] {
            set digits = 1;
        };
    };
    expr ncode   = byte_at[what, 0] == 'N' as i64 && byte_at[what, 1] >= '0' as i64 && byte_at[what, 1] <= '9' as i64;
    expr lintish = digits == 0 || ncode;
    if[lintish] {
        expr ea = vec_new[];
        vec_push[ea, "--explain"];
        vec_push[ea, cstr_at[what]];
        if[harness_run["nit", ea] == 0] {
            return 0;
        };
    };
    if[zork_explain_card[what] == 1] {
        return 0;
    };
    return 0 -% 1;
}

/*
 * sig explain [CODE] --about FILE:LINE: the file is checked by a compile of
 * its own, which prints only the report at that line (zork/related), as a
 * paragraph with its context and the other reports of the same name.
 */
func explain_about[code: i64, at: i64] return[i64] {
    expr n     = cstr_len[cstr_at[at]];
    mut c: i64 = n;
    limit[c > 0 && byte_of[at +% c -% 1] >= '0' as i64 && byte_of[at +% c -% 1] <= '9' as i64][c -%= 1] {};
    if[c < 2 || c == n || byte_of[at +% c -% 1] != ':' as i64] {
        err_cstr["sig explain: --about takes FILE:LINE, not "];
        err_cstr[cstr_at[at]];
        err_cstr["\n"];
        return 2;
    };
    expr path = cstr_at[cstr_copy[at, c -% 1]];
    if[path_exists[cstr_addr[path]] == 0] {
        err_cstr["sig explain: cannot read "];
        err_cstr[path];
        err_cstr["\n"];
        return 2;
    };
    expr o = buf_new[128];
    buf_cstr[o, "zork-about="];
    buf_mem[o, at +% c, n -% c];
    buf_byte[o, 58];
    if[code != 0] {
        buf_cstr[o, cstr_at[code]];
    };
    buf_byte[o, 58];
    buf_cstr[o, path];
    buf_byte[o, 0];
    expr av = vec_new[];
    vec_push[av, gget_G_self[]];
    vec_push[av, path];
    vec_push[av, "-S"];
    vec_push[av, "-o"];
    vec_push[av, "/dev/null"];
    vec_push[av, "-Z"];
    vec_push[av, "zork-prose"];
    vec_push[av, "-Z"];
    vec_push[av, "zork-max-errors=0"];
    vec_push[av, "-Z"];
    vec_push[av, cstr_at[buf_data[o]]];
    return drv_run[av, cstr_at[0], 0];
}

// sig explain [--md] [--all] WHAT | --concepts | --facts FILE...
export func explain_cli[argc: i64, argv: i64] return[i64] {
    mut what: i64  = 0;
    mut facts: i64 = 0;
    mut bad: i64   = 0;
    mut about: i64 = 0;
    mut i: i64     = 2;
    limit[i < argc][i +%= 1] {
        expr a = cstr_addr[cli_argv_at[argv, i]];
        if[cstr_eq[a, "--md"] == 1] {
            zd_set_md[1];
        } elif[cstr_eq[a, "--all"] == 1] {
            set G_all = 1;
        } elif[cstr_eq[a, "--about"] == 1] {
            set i +%= 1;
            if[i >= argc] {
                return cli_usage["explain", 2];
            };
            set about = cstr_addr[cli_argv_at[argv, i]];
        } elif[cstr_eq[a, "--facts"] == 1] {
            set facts = 1;
        } elif[cstr_eq[a, "--realise"] == 1] {
            // each later argument is a sentence spec (zork/nlg/spec), one
            // realised sentence per line: a test hook for the paragraph engine
            expr b     = buf_new[1024];
            mut j: i64 = i +% 1;
            limit[j < argc][j +%= 1] {
                expr sp = cstr_addr[cli_argv_at[argv, j]];
                zs_paragraph[b, sp, cstr_len[cstr_at[sp]]];
                buf_byte[b, 10];
            };
            out[b];
            return 0;
        } elif[cstr_eq[a, "--concepts"] == 1] {
            expr b = buf_new[4096];
            buf_cstr[b, "Concepts (sig explain NAME):\n"];
            zd_concept_list[b];
            out[b];
            return 0;
        } elif[facts == 1] {
            // --facts takes many files: a file that does not parse is
            // reported and skipped
            set what = a;
            set bad |= facts_file[a];
        } elif[what == 0] {
            set what = a;
        } else {
            // the words of an inline declaration, joined
            expr b = buf_new[128];
            buf_cstr[b, cstr_at[what]];
            buf_byte[b, 32];
            buf_cstr[b, cstr_at[a]];
            buf_byte[b, 0];
            set what = buf_data[b];
        };
    };
    if[about != 0] {
        return explain_about[what, about];
    };
    if[what == 0] {
        return cli_usage["explain", 2];
    };
    if[facts == 1] {
        return bad;
    };
    expr n = cstr_len[cstr_at[what]];
    // a concept (no digits, no path)
    expr ci = zd_concept_find[what, n];
    if[ci >= 0] {
        expr b = buf_new[2048];
        zd_concept_render[b, ci];
        out[b];
        return 0;
    };
    if[decl_text[what] == 1] {
        return explain_text[what];
    };
    expr pr = try_path[what];
    if[pr >= 0] {
        return pr;
    };
    if[has_byte[what, 32] == 0 && has_byte[what, 47] == 0 && explain_code[what] == 0] {
        return 0;
    };
    if[has_byte[what, 91] == 1 || has_byte[what, 58] == 1] {
        // a type or binding: sigdecl's own sentence
        expr av = fe_alloc[40];
        @unsafe {
            set deref[bitcast[av, rawptr], i64]       = cstr_addr["sig"];
            set deref[bitcast[av +% 8, rawptr], i64]  = cstr_addr["decl"];
            set deref[bitcast[av +% 16, rawptr], i64] = cstr_addr["explain"];
            set deref[bitcast[av +% 24, rawptr], i64] = what;
            set deref[bitcast[av +% 32, rawptr], i64] = 0;
        };
        return sd_cli[4, av];
    };
    err_cstr["sig explain: nothing named "];
    err_cstr[cstr_at[what]];
    expr nb = buf_new[128];
    if[zd_concept_near[nb, what, n] > 0] {
        buf_byte[nb, 0];
        err_cstr[" (concepts: "];
        err_cstr[cstr_at[buf_data[nb]]];
        err_cstr[")"];
    };
    err_cstr["\n  it takes a code (S009), a lint, a concept (sig explain --concepts),\n  a FILE.sig, FILE.sig::NAME, std::module::NAME or a declaration\n"];
    return 2;
}
