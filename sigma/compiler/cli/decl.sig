/*
 * compiler/cli/decl.sig — `sigc decl`, sigdecl on the command line.
 *
 *   sigc decl explain 'mut buf: array[u8, 16]'
 *   buf is a mutable binding holding an array of 16 unsigned 8-bit integers.
 *   sigc decl explain 'own mut slice[u8]'
 *   an owned, mutable slice of unsigned 8-bit integers.
 *   sigc decl print 'func f[x: i64] return[i64]'
 *   sigc decl query 'mut x: own slice[u8]'
 *   sigc decl declare 'buf as mutable array of 16 bytes'
 *   sigc decl c 'char *argv[]'      sigc decl to-c 'func f[p: ptr[u8]] return[i32]'
 *
 * The text is read by the compiler's own lexer and parser as a source named
 * <decl>: a declaration as it is, a bare type as `type __sigdecl = T;`. A
 * function with no body gets an empty one. Parse errors are ordinary Zork
 * reports.
 */

// the words a declaration can start with (anything else is read as a type)
use[SD_ALIAS, SD_BINDING, SD_CONST, SD_FUNC, SD_STORE, SD_TYPE from sigma::zork::sigdecl::kinds];
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    err_cstr,
    err_mem,
    fe_alloc,
    out_buf,
    range_is,
    str_of,
    from rt
];
use[node_next from node];
use[zork_add_source from sigma::zork::sources];
use[zork_error_count from sigma::zork::zork];
use[sd_a, sd_kind, sd_name, sd_name_len, sd_new, sd_set_a from sigma::zork::sigdecl::model];
use[sd_from_item from sigma::zork::sigdecl::build];
use[sd_arity, sd_effect_level, sd_elem, sd_is_mut, sd_owns from sigma::zork::sigdecl::query];
use[sd_explain, sd_scope_add, sd_scope_reset from sigma::zork::sigdecl::explain];
use[sd_print, sd_print_type from sigma::zork::sigdecl::print];
use[sd_declare, sd_declare_error from sigma::zork::sigdecl::declare];
use[sd_c_error, sd_from_c, sd_to_c from sigma::zork::sigdecl::c];
use[lex_count, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[parse_program from sigma::compiler::infrastructure::parser::program];
use[cli_argv_at from sigma::compiler::cli::args];
use[cli_usage from sigma::compiler::cli::help];
use[program_items from sigma::compiler::features::declarations::ast];

// is s a word that starts a declaration?
func is_decl_start[s: str] return[i64] {
    return match s {
        "expr" => 1,
        "const" => 1,
        "type" => 1,
        "store" => 1,
        "func" => 1,
        "pure" => 1,
        "@unsafe" => 1,
        "@comptime" => 1,
        "public" => 1,
        "export" => 1,
        "private" => 1,
        "internal" => 1,
        "readonly" => 1,
        "effect" => 1,
        "noalias" => 1,
        _ => 0,
    };
}

func sd_is_decl_word[p: i64, n: i64, rest: i64, rn: i64] return[i64] {
    if[range_is[p, n, "mut"] == 1] {
        // mut x: T, mut x = v: a binding; mut slice[u8]: a type (the word
        // after mut is followed by '[')
        if[rn == 0] {
            return 0;
        };
        return match byte_at[rest +% rn, 0] == '[' as i64 {
            true => 0,
            false => 1,
        };
    };
    if[is_decl_start[str_of[p, n]] == 1] {
        return 1;
    };
    if[range_is[p, n, "isolated"] == 1] {
        // isolated func f: a function; isolated T: a type
        return range_is[rest, rn, "func"];
    };
    return 0;
}

// the end of the word at i; a leading '@' is part of it (@unsafe, @comptime)
func sd_word_end[p: i64, n: i64, i: i64] return[i64] {
    mut j: i64 = i;
    if[j < n && byte_of[p +% j] == '@' as i64] {
        set j +%= 1;
    };
    limit[j < n][j +%= 1] {
        expr c = byte_of[p +% j];
        if[!((c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95)] {
            return j;
        };
    };
    return n;
}

func sd_skip_space[p: i64, n: i64, i: i64] return[i64] {
    mut j: i64 = i;
    limit[j < n && (byte_of[p +% j] == ' ' as i64 || byte_of[p +% j] == '\t' as i64 || byte_of[p +% j] == '\n' as i64)][j +%= 1] {
    };
    return j;
}

// the input length without trailing whitespace or one optional ';'
func sd_trim_end[p: i64, n: i64] return[i64] {
    mut m: i64 = n;
    limit[m > 0 && (byte_of[p +% m -% 1] == ' ' as i64 || byte_of[p +% m -% 1] == '\t' as i64 || byte_of[p +% m -% 1] == '\n' as i64 || byte_of[p +% m -% 1] == '\r' as i64)][m -%= 1] {
    };
    if[m > 0 && byte_of[p +% m -% 1] == ';' as i64] {
        set m -%= 1;
    };
    limit[m > 0 && (byte_of[p +% m -% 1] == ' ' as i64 || byte_of[p +% m -% 1] == '\t' as i64 || byte_of[p +% m -% 1] == '\n' as i64 || byte_of[p +% m -% 1] == '\r' as i64)][m -%= 1] {
    };
    return m;
}

// 1 when the text holds a '{'
func sd_has_brace[p: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[byte_of[p +% i] == '{' as i64] {
            return 1;
        };
    };
    return 0;
}

// is s a word that starts a function declaration?
func is_func_word[s: str] return[i64] {
    return match s {
        "func" => 1,
        "pure" => 1,
        "@unsafe" => 1,
        "@comptime" => 1,
        "isolated" => 1,
        "readonly" => 1,
        "effect" => 1,
        "noalias" => 1,
        _ => 0,
    };
}

// the source sigdecl gives the parser for the text [p, n); *is_type set to 1
// when it was read as a bare type
func sd_wrap[p: i64, n: i64, is_type: i64] return[i64] {
    @unsafe {
        expr b  = buf_new[n +% 64];
        expr s  = sd_skip_space[p, n, 0];
        expr e  = sd_word_end[p, n, s];
        expr r  = sd_skip_space[p, n, e];
        expr re = sd_word_end[p, n, r];
        if[sd_is_decl_word[p +% s, e -% s, p +% r, re -% r] == 0] {
            expr m = sd_trim_end[p, n];
            buf_cstr[b, "type __sigdecl = "];
            buf_mem[b, p, m];
            buf_cstr[b, ";\n"];
            set deref[bitcast[is_type, rawptr], i64] = 1;
            return b;
        };
        set deref[bitcast[is_type, rawptr], i64] = 0;
        buf_mem[b, p, n];
        // trim whitespace and one optional ';' so the ending can be chosen
        expr m   = sd_trim_end[buf_data[b], buf_len[b]];
        expr out = buf_new[m +% 16];
        buf_mem[out, buf_data[b], m];
        expr fw        = p +% s;
        expr fn        = e -% s;
        mut is_fn: i64 = 0;
        if[is_func_word[str_of[fw, fn]] == 1] {
            set is_fn = 1;
        };
        if[m > 0 && byte_of[buf_data[out] +% m -% 1] == '}' as i64] {
            // ends with a body or a store's members
            buf_byte[out, 10];
        } elif[is_fn == 1 && sd_has_brace[buf_data[out], buf_len[out]] == 0] {
            buf_cstr[out, " { }\n"];
        } else {
            buf_cstr[out, ";\n"];
        };
        return out;
    };
}

// the text of argv[k..argc) joined with spaces
func sd_join_args[argc: i64, argv: i64, k: i64] return[i64] {
    expr b     = buf_new[128];
    mut i: i64 = k;
    limit[i < argc][i +%= 1] {
        if[i > k] {
            buf_byte[b, 32];
        };
        buf_cstr[b, cli_argv_at[argv, i]];
    };
    return b;
}

func sd_usage[] return[i64] {
    return cli_usage["decl", 2];
}

// 1 when the Sigma text in b parses (the round trip of declare and c)
func sd_parses[b: i64] return[i64] {
    expr is_type = fe_alloc[8];
    expr src     = sd_wrap[buf_data[b], buf_len[b], is_type];
    expr sid     = zork_add_source["<decl>", buf_data[src], buf_len[src]];
    expr toks    = lex_source[sid, buf_data[src], buf_len[src]];
    parse_program[toks, lex_count[], sid, 0];
    if[zork_error_count[] > 0] {
        return 0;
    };
    return 1;
}

// sigc decl declare <english> / sigc decl c <C declaration>: the Sigma, after
// it parses again with the compiler's parser
func sd_cli_build[argc: i64, argv: i64, from_c: i64] return[i64] {
    if[argc < 4] {
        return sd_usage[];
    };
    expr text  = sd_join_args[argc, argv, 3];
    mut r: i64 = 0;
    if[from_c == 1] {
        set r = sd_from_c[buf_data[text], buf_len[text]];
    } else {
        set r = sd_declare[buf_data[text], buf_len[text]];
    };
    if[r == 0] {
        err_cstr["sigc decl: "];
        if[from_c == 1] {
            err_cstr[sd_c_error[]];
        } else {
            err_cstr[sd_declare_error[]];
        };
        err_cstr["\n"];
        return 1;
    };
    expr out = buf_new[128];
    sd_print[out, r];
    if[sd_parses[out] == 0] {
        // a printer bug, never advice: say so instead of printing it
        err_cstr["sigc decl: internal: the Sigma it wrote does not parse: "];
        err_mem[buf_data[out], buf_len[out]];
        err_cstr["\n"];
        return 1;
    };
    buf_byte[out, 10];
    out_buf[1, out];
    return 0;
}

func sd_kind_word[r: i64] return[cstr] {
    expr k = sd_kind[r];
    if[k == SD_BINDING] { return "binding"; };
    if[k == SD_FUNC] { return "func"; };
    if[k == SD_ALIAS] { return "alias"; };
    if[k == SD_STORE] { return "store"; };
    if[k == SD_CONST] { return "const"; };
    return "type";
}

func sd_fact[b: i64, key_text: cstr, v: i64] {
    buf_cstr[b, key_text];
    buf_byte[b, 61];
    buf_int[b, v];
    buf_byte[b, 10];
}

// the query facts of one record
func sd_query_out[b: i64, r: i64] {
    buf_cstr[b, "kind="];
    buf_cstr[b, sd_kind_word[r]];
    buf_byte[b, 10];
    if[sd_kind[r] != SD_TYPE] {
        buf_cstr[b, "name="];
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_byte[b, 10];
    };
    sd_fact[b, "mut", sd_is_mut[r]];
    sd_fact[b, "owns", sd_owns[r]];
    sd_fact[b, "arity", sd_arity[r]];
    sd_fact[b, "effect", sd_effect_level[r]];
    expr el = sd_elem[sd_a[r]];
    if[el != 0] {
        buf_cstr[b, "elem="];
        sd_print_type[b, el];
        buf_byte[b, 10];
    };
}

// sigc decl <verb> <text ...>: 0, 1 when the text does not parse, 2 for usage
export func sd_cli[argc: i64, argv: i64] return[i64] {
    @unsafe {
        if[argc < 4] {
            return sd_usage[];
        };
        expr verb   = cstr_addr[cli_argv_at[argv, 2]];
        mut vk: i64 = 0;
        if[cstr_eq[verb, "explain"] == 1] {
            set vk = 1;
        } elif[cstr_eq[verb, "print"] == 1] {
            set vk = 2;
        } elif[cstr_eq[verb, "query"] == 1] {
            set vk = 3;
        } elif[cstr_eq[verb, "to-c"] == 1] {
            set vk = 4;
        } elif[cstr_eq[verb, "declare"] == 1 || cstr_eq[verb, "c"] == 1] {
            return sd_cli_build[argc, argv, cstr_eq[verb, "c"]];
        } else {
            return sd_usage[];
        };
        expr text    = sd_join_args[argc, argv, 3];
        expr is_type = fe_alloc[8];
        expr src     = sd_wrap[buf_data[text], buf_len[text], is_type];
        expr sid     = zork_add_source["<decl>", buf_data[src], buf_len[src]];
        expr toks    = lex_source[sid, buf_data[src], buf_len[src]];
        expr prog    = parse_program[toks, lex_count[], sid, 0];
        if[zork_error_count[] > 0] {
            return 1;
        };
        expr out = buf_new[256];
        // the input's own aliases and stores name its types (sd_set_scope)
        sd_scope_reset[];
        mut sc: i64 = program_items[prog];
        limit[sc != 0] {
            expr sr = sd_from_item[sc];
            if[sr != 0] {
                sd_scope_add[sr];
            };
            set sc = node_next[sc];
        };
        mut it: i64   = program_items[prog];
        mut seen: i64 = 0;
        limit[it != 0] {
            mut r: i64 = sd_from_item[it];
            if[r != 0] {
                if[deref[bitcast[is_type, rawptr], i64] == 1 && sd_kind[r] == SD_ALIAS] {
                    // the wrapper's alias stands for the bare type
                    expr t = sd_new[SD_TYPE];
                    sd_set_a[t, sd_a[r]];
                    set r = t;
                };
                if[seen > 0 && vk == 3] {
                    buf_byte[out, 10];
                };
                if[vk == 1] {
                    sd_explain[out, r];
                } elif[vk == 2] {
                    sd_print[out, r];
                } elif[vk == 4] {
                    expr noc: cstr = cstr_at[sd_to_c[out, r]];
                    if[noc != null] {
                        err_cstr["sigc decl: no C form for "];
                        err_cstr[noc];
                        err_cstr["\n"];
                    };
                } else {
                    sd_query_out[out, r];
                };
                if[vk != 3] {
                    buf_byte[out, 10];
                };
                set seen +%= 1;
            };
            set it = node_next[it];
        };
        if[seen == 0] {
            err_cstr["sigc decl: no declaration sigdecl can read\n"];
            return 1;
        };
        out_buf[1, out];
        return 0;
    };
}
