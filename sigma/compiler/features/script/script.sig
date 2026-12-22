/*
 * features/script/script — SigScript (.sigs) files (docs/internals/sigscript-syntax.md).
 *
 * A .sigs file is Sigma plus a closed list of deltas. This module owns the
 * deltas of the first slice:
 *
 *   - the #! line (blanked before lexing, so positions stay right)
 *   - top-level statements: parsed in source order into the script's body,
 *     which becomes the program's main. Bindings made there are the body's
 *     locals, never module globals.
 *   - the body's return type: i64 when it uses no `?`, else i64!_ with
 *     every `return e;` of the body made `return Ok[e];`, so `?` works at the
 *     top level and an Err reaching the end is reported through zork
 *     (add_result_main, exit status 1).
 */

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    NODE_SIZE,
    PH_SEMANTIC,
    TOK_SIZE,
    T_ATNAME,
    T_COMMA,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_QUESTION,
    T_RBRACE,
    T_RBRACK,
    T_SEMI,
    T_STR,
    from defs
];
use[
    KW_CLOSURE,
    KW_EXPR,
    KW_FOREIGN,
    KW_GUARD,
    KW_HALT,
    KW_IF,
    KW_LIMIT,
    KW_MATCH,
    KW_MUT,
    KW_OP,
    KW_OVER,
    KW_RETURN,
    KW_SET,
    KW_UNSAFE,
    N_APPLY,
    N_ARM,
    N_BLOCK,
    N_BLOCKEXPR,
    N_EXPRSTMT,
    N_FUNC,
    N_GUARD,
    N_HALT,
    N_HANDLE,
    N_IDENT,
    N_IF,
    N_INT,
    N_LIMIT,
    N_MATCH,
    N_OVER,
    N_RETURN,
    W_BENCH,
    W_CAPS,
    W_CONSTRAINT,
    W_DEFAULTS,
    W_DERIVE,
    W_INTERFACE,
    W_INTERNC,
    W_MODE,
    W_PRED,
    W_PREDICATE,
    W_SYNTAX,
    W_TEST,
    W_TIMELINE,
    W_ZORK,
    from syntax
];
use[buf_cstr, buf_cstr_copy, buf_data, buf_len, buf_new, cstr_at, cstr_len, fe_alloc, mem_eq, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_d,
    node_e,
    node_f,
    node_kind,
    node_next,
    node_pos,
    node_set_a,
    node_set_b,
    node_set_next,
    node_set_pos,
    node_set_src,
    node_src,
    from node
];
use[as_tok, tok_txt from records];
use[zork_report from sigma::zork::zork];
use[lex_count, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[ext_find from sigma::compiler::features::comptime::parse];
use[looks_like_decl, parse_program from sigma::compiler::core::hooks];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_tok,
    expect,
    gget_G_psrc,
    list_push,
    peek_kind,
    tok_at,
    from sigma::compiler::infrastructure::parser::cursor
];
use[drv_libdir from sigma::compiler::driver::driver];

mut G_script: i64     = 0; // 1 while parsing a .sigs root
mut G_body_head: i64  = 0; // the body's statements (a list cell)
mut G_body_tail: i64  = 0;
mut G_body_try: i64   = 0; // 1 when a body statement uses `?`
mut G_body_first: i64 = 0; // the first body statement, for positions
mut G_script_src: i64 = 0; // the root's source id: another source parsed meanwhile is not the script

// does path end in .sigs?
export func script_path[path: i64] return[i64] {
    @unsafe {
        mut n: i64 = 0;
        limit[deref[bitcast[path +% n, rawptr], u8] != 0][n +%= 1] {};
        if[n < 5] {
            return 0;
        };
        return mem_eq[path +% n -% 5, 5, ".sigs", 5];
    };
}

// parse source sid as a script (1) or as ordinary Sigma (0)
export func script_set_mode[on: i64, sid: i64] {
    set G_script     = on;
    set G_script_src = sid;
    set G_body_head  = fe_alloc[8];
    set G_body_tail  = 0;
    set G_body_try   = 0;
    set G_body_first = 0;
}

// parse an imported module (source sid) in script mode, or not, without
// disturbing a script being parsed: the saved state, for script_leave
export func script_enter[on: i64, sid: i64] return[i64] {
    @unsafe {
        expr sv                                   = fe_alloc[56];
        set deref[bitcast[sv, rawptr], i64]       = G_script;
        set deref[bitcast[sv +% 8, rawptr], i64]  = G_script_src;
        set deref[bitcast[sv +% 16, rawptr], i64] = G_body_head;
        set deref[bitcast[sv +% 24, rawptr], i64] = G_body_tail;
        set deref[bitcast[sv +% 32, rawptr], i64] = G_body_try;
        set deref[bitcast[sv +% 40, rawptr], i64] = G_body_first;
        script_set_mode[on, sid];
        return sv;
    };
}

// back to the state script_enter saved; the imported body is dropped
export func script_leave[sv: i64] {
    @unsafe {
        set G_script     = deref[bitcast[sv, rawptr], i64];
        set G_script_src = deref[bitcast[sv +% 8, rawptr], i64];
        set G_body_head  = deref[bitcast[sv +% 16, rawptr], i64];
        set G_body_tail  = deref[bitcast[sv +% 24, rawptr], i64];
        set G_body_try   = deref[bitcast[sv +% 32, rawptr], i64];
        set G_body_first = deref[bitcast[sv +% 40, rawptr], i64];
    };
}

// the #! line becomes spaces, so line and column numbers do not move
export func script_blank_shebang[data: i64, n: i64] {
    @unsafe {
        if[n < 2 || deref[bitcast[data, rawptr], u8] != 35 || deref[bitcast[data +% 1, rawptr], u8] != 33] {
            return;
        };
        mut i: i64 = 0;
        limit[i < n && deref[bitcast[data +% i, rawptr], u8] != 10][i +%= 1] {
            set deref[bitcast[data +% i, rawptr], u8] = 32;
        };
    };
}

// an identifier that starts a declaration rather than a statement
export func item_word[] return[i64] {
    if[ext_find[cur_tok[], 3] != 0] {
        return 1;
    };
    if[ext_find[cur_tok[], 2] != 0] {
        return 0;
    };
    expr k1 = peek_kind[1];
    expr k2 = peek_kind[2];
    if[at_id[W_ZORK] == 1 && k1 == T_IDENT && k2 == T_IDENT] {
        return 1;
    };
    if[at_id[W_SYNTAX] == 1 && (k1 == T_IDENT || k1 == KW_EXPR) && k2 == T_IDENT] {
        return 1;
    };
    if[(at_id[W_MODE] == 1 || at_id[W_DERIVE] == 1 || at_id[W_DEFAULTS] == 1) && k1 == T_LBRACK] {
        return 1;
    };
    if[at_id[W_TIMELINE] == 1 && k1 == T_LBRACE] {
        return 1;
    };
    if[(at_id[W_PRED] == 1 || at_id[W_PREDICATE] == 1 || at_id[W_CONSTRAINT] == 1 || at_id[W_INTERFACE] == 1) && k1 == T_IDENT] {
        return 1;
    };
    if[(at_id[W_TEST] == 1 || at_id[W_BENCH] == 1) && k1 == T_STR] {
        return 1;
    };
    if[at_id[W_INTERNC] == 1] {
        return 1;
    };
    if[at_id[W_CAPS] == 1 && k1 == T_LBRACK] {
        return 1;
    };
    return 0;
}

// in a script, does the current token start a top-level statement?
export func script_at_stmt[] return[i64] {
    if[G_script == 0 || gget_G_psrc[] != G_script_src] {
        return 0;
    };
    expr k = cur_kind[];
    if[k == KW_EXPR || k == KW_MUT || k == KW_SET || k == KW_IF || k == KW_LIMIT || k == KW_OVER || k == KW_MATCH] {
        return 1;
    };
    if[k == KW_GUARD || k == KW_RETURN || k == KW_HALT || k == T_LBRACE] {
        return 1;
    };
    if[k == KW_UNSAFE && peek_kind[1] == T_LBRACE] {
        return 1;
    };
    if[k == KW_OP] {
        // `op name[...] ... {` is an op declaration
        if[peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACK && looks_like_decl[] == 1] {
            return 0;
        };
        return 1;
    };
    if[k == T_IDENT] {
        if[item_word[] == 1] {
            return 0;
        };
        return 1;
    };
    return 0;
}

// a body statement parsed from tokens [t0, t1): keep it, note a `?`
export func script_take[st: i64, t0: i64, t1: i64] {
    if[st == 0] {
        return;
    };
    if[G_body_first == 0] {
        set G_body_first = st;
    };
    // a `?` of the body's own, not of a closure inside it
    mut i: i64 = t0;
    limit[i < t1][i +%= 1] {
        expr k = as_tok[tok_at[i]].kind;
        if[k == T_QUESTION] {
            set G_body_try = 1;
        } elif[k == KW_CLOSURE] {
            limit[i < t1 && as_tok[tok_at[i]].kind != T_LBRACE][i +%= 1] {};
            mut depth: i64 = 0;
            limit[i < t1][i +%= 1] {
                expr bk = as_tok[tok_at[i]].kind;
                if[bk == T_LBRACE] {
                    set depth += 1;
                } elif[bk == T_RBRACE] {
                    set depth -= 1;
                    if[depth == 0] {
                        break;
                    };
                };
            };
        };
    };
    set G_body_tail = list_push[G_body_head, G_body_tail, st];
}

// a fresh node of kind k at like's position
func node_like[k: i64, like: i64] return[i64] {
    @unsafe {
        expr n                             = fe_alloc[NODE_SIZE];
        set deref[bitcast[n, rawptr], i64] = k;
        node_set_pos[n, node_pos[like]];
        node_set_src[n, node_src[like]];
        return n;
    };
}

// a body `return e;` in i64!_ mode: Ok[e] (Ok[0] for a bare return), unless
// it already returns Ok[...] or Err[...]
func wrap_return[r: i64] {
    expr v = node_a[r];
    if[v != 0 && node_kind[v] == N_APPLY] {
        expr cal = node_a[v];
        if[cal != 0 && node_kind[cal] == N_IDENT && node_b[cal] == 2 && (mem_eq[node_a[cal], 2, "Ok", 2] == 1)] {
            return;
        };
        if[cal != 0 && node_kind[cal] == N_IDENT && node_b[cal] == 3 && mem_eq[node_a[cal], 3, "Err", 3] == 1] {
            return;
        };
    };
    mut val: i64 = v;
    if[val == 0] {
        set val = node_like[N_INT, r];
        node_set_a[val, "0"];
        node_set_b[val, cstr_at[1]];
    };
    expr ok = node_like[N_IDENT, r];
    node_set_a[ok, "Ok"];
    node_set_b[ok, cstr_at[2]];
    expr app = node_like[N_APPLY, r];
    node_set_a[app, cstr_at[ok]];
    node_set_next[val, 0];
    node_set_b[app, cstr_at[val]];
    node_set_a[r, cstr_at[app]];
}

// a bare `return;` in i64 mode: return 0;
func zero_return[r: i64] {
    if[node_a[r] != 0] {
        return;
    };
    expr val = node_like[N_INT, r];
    node_set_a[val, "0"];
    node_set_b[val, cstr_at[1]];
    node_set_a[r, cstr_at[val]];
}

/*
 * 1 when a script statement has no path that falls through to the next one.
 * The synthetic main's default return is only needed when the body's final
 * statement can fall through; leaving it after an explicit return creates a
 * spurious unreachable-code diagnostic in sigc nit.
 */
func script_always_leaves[s: i64] return[i64] {
    if[s == 0] {
        return 0;
    };
    expr k = node_kind[s];
    if[k == N_RETURN || k == N_HALT] {
        return 1;
    };
    if[k == N_BLOCK] {
        mut last: i64 = node_a[s];
        if[last == 0] {
            return 0;
        };
        limit[node_next[last] != 0] {
            set last = node_next[last];
        };
        return script_always_leaves[last];
    };
    if[k == N_IF] {
        if[node_c[s] == 0] {
            return 0;
        };
        if[script_always_leaves[node_b[s]] == 1 && script_always_leaves[node_c[s]] == 1] {
            return 1;
        };
    };
    return 0;
}

// every return of the body's own statements (not of closures inside them)
func fix_returns[n: i64, wrap: i64] {
    mut it: i64 = n;
    limit[it != 0] {
        fix_return_in[it, wrap];
        set it = node_next[it];
    };
}

func fix_return_in[s: i64, wrap: i64] {
    expr k = node_kind[s];
    if[k == N_RETURN] {
        if[wrap == 1] {
            wrap_return[s];
        } else {
            zero_return[s];
        };
    } elif[k == N_BLOCK] {
        fix_returns[node_a[s], wrap];
    } elif[k == N_IF] {
        fix_return_in_opt[node_b[s], wrap];
        fix_return_in_opt[node_c[s], wrap];
    } elif[k == N_GUARD] {
        fix_return_in_opt[node_b[s], wrap];
    } elif[k == N_LIMIT] {
        fix_return_in_opt[node_d[s], wrap];
    } elif[k == N_OVER] {
        fix_return_in_opt[node_f[s], wrap];
    } elif[k == N_EXPRSTMT || k == N_BLOCKEXPR] {
        // match / if / a block written as a statement
        fix_return_in_opt[node_a[s], wrap];
    } elif[k == N_HANDLE] {
        // its body only: an arm has no return
        fix_return_in_opt[node_a[s], wrap];
    } elif[k == N_MATCH] {
        mut arm: i64 = node_b[s];
        limit[arm != 0] {
            if[node_kind[arm] == N_ARM] {
                fix_return_in_opt[node_c[arm], wrap];
            };
            set arm = node_next[arm];
        };
    };
}

func fix_return_in_opt[s: i64, wrap: i64] {
    if[s != 0] {
        fix_return_in[s, wrap];
    };
}

// the program's main from the body (nothing when the script has no body)
export func add_script_main[prog: i64] {
    @unsafe {
        expr body    = deref[bitcast[G_body_head, rawptr], i64];
        set G_script = 0;
        if[body == 0] {
            return;
        };
        mut it: i64   = node_a[prog];
        mut last: i64 = 0;
        limit[it != 0] {
            if[node_kind[it] == N_FUNC && node_b[it] == 4 && mem_eq[node_a[it], 4, "main", 4] == 1] {
                zork_report[
                    PH_SEMANTIC,
                    "S114",
                    "A script with top-level statements has no func main: its statements are the entry point (sigscript-syntax 2.2)",
                    node_src[it],
                    node_pos[it],
                ];
                return;
            };
            set last = it;
            set it   = node_next[it];
        };
        expr b = buf_new[128];
        if[G_body_try == 1] {
            buf_cstr[b, "func main[] return[i64!_] {\n    return Ok[0];\n}\n"];
        } else {
            buf_cstr[b, "func main[] return[i64] {\n    return 0;\n}\n"];
        };
        expr sid  = node_src[prog];
        expr toks = lex_source[sid, buf_data[b], buf_len[b]];
        expr glue = parse_program[toks, lex_count[], sid, 0];
        expr fn   = node_a[glue];
        fix_returns[body, G_body_try];
        // the body's statements, then the glue's final return
        expr blk    = node_e[fn];
        expr fin    = node_a[blk];
        mut bt: i64 = body;
        limit[node_next[bt] != 0] {
            set bt = node_next[bt];
        };
        if[script_always_leaves[bt] == 0] {
            node_set_next[bt, fin];
        };
        node_set_a[blk, cstr_at[body]];
        node_set_pos[fn, node_pos[G_body_first]];
        if[last == 0] {
            node_set_a[prog, cstr_at[fn]];
        } else {
            node_set_next[last, fn];
        };
    };
}

/*
 * ── capabilities (sigscript-syntax 2.5) ─────────────────────────────────
 * caps[fs, proc]; states what a script may do. A capability is granted by
 * name; with no caps[...] item a script has every capability but unsafe and
 * ffi. A user module's import of a std module needs that module's
 * capability (std's own imports among themselves need none), so a helper
 * module cannot do what the script may not. In the script's own text,
 * @unsafe needs unsafe and foreign / @asm / @sigil need ffi.
 */
public const CAP_FS: i64      = 1;
public const CAP_PROC: i64    = 2;
public const CAP_NET: i64     = 4;
public const CAP_ENV: i64     = 8;
public const CAP_TIME: i64    = 16;
public const CAP_THREAD: i64  = 32;
public const CAP_FFI: i64     = 64;
public const CAP_UNSAFE: i64  = 128;
public const CAP_DEFAULT: i64 = 63; // all but ffi and unsafe

mut G_caps: i64      = 63;
mut G_caps_on: i64   = 0; // 1 while the root is a script (top-level compile)
mut G_caps_seen: i64 = 0; // capabilities already reported missing

// the capability a name spells, or 0
func cap_named[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "fs"] == 1] { return CAP_FS; };
    if[range_is[p, n, "proc"] == 1] { return CAP_PROC; };
    if[range_is[p, n, "net"] == 1] { return CAP_NET; };
    if[range_is[p, n, "env"] == 1] { return CAP_ENV; };
    if[range_is[p, n, "time"] == 1] { return CAP_TIME; };
    if[range_is[p, n, "thread"] == 1] { return CAP_THREAD; };
    if[range_is[p, n, "ffi"] == 1] { return CAP_FFI; };
    if[range_is[p, n, "unsafe"] == 1] { return CAP_UNSAFE; };
    return 0;
}

func cap_name[c: i64] return[cstr] {
    if[c == CAP_FS] { return "fs"; };
    if[c == CAP_PROC] { return "proc"; };
    if[c == CAP_NET] { return "net"; };
    if[c == CAP_ENV] { return "env"; };
    if[c == CAP_TIME] { return "time"; };
    if[c == CAP_THREAD] { return "thread"; };
    if[c == CAP_FFI] { return "ffi"; };
    return "unsafe";
}

// is the parser at a script's caps[...] item?
export func script_at_caps[] return[i64] {
    if[G_script == 0 || gget_G_psrc[] != G_script_src] {
        return 0;
    };
    if[at_id[W_CAPS] == 1 && peek_kind[1] == T_LBRACK] {
        return 1;
    };
    return 0;
}

// caps[name, ...]; at the top level of a script (the parser is at `caps`)
export func script_parse_caps[] {
    advance[];
    expect[T_LBRACK, "'['"];
    mut m: i64 = 0;
    limit[cur_kind[] == T_IDENT || cur_kind[] == KW_UNSAFE] {
        expr t = cur_tok[];
        expr c = cap_named[tok_txt[t], as_tok[t].len];
        if[c == 0] {
            zork_report[
                PH_SEMANTIC,
                "S117",
                "Unknown capability: caps[...] takes fs, proc, net, env, time, thread, ffi and unsafe",
                gget_G_psrc[],
                tok_pos[t],
            ];
        };
        set m = m | c;
        advance[];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    expect[T_RBRACK, "']'"];
    accept[T_SEMI];
    set G_caps = m;
}

// check capabilities for this compile (the top-level compile of a script)
export func script_caps_begin[on: i64] {
    set G_caps_on   = on;
    set G_caps      = CAP_DEFAULT;
    set G_caps_seen = 0;
}

// the capability a std module needs (its path relative to the library root,
// a/b/c without .sig), or 0
func cap_of_std[rel: i64] return[i64] {
    expr n = cstr_len[cstr_at[rel]];
    if[n >= 6 && mem_eq[rel, 6, "std/fs", 6] == 1] { return CAP_FS; };
    if[n >= 15 && mem_eq[rel, 15, "std/process/env", 15] == 1] { return CAP_ENV; };
    if[n >= 16 && mem_eq[rel, 16, "std/process/args", 16] == 1] { return 0; };
    if[n >= 11 && mem_eq[rel, 11, "std/process", 11] == 1] { return CAP_PROC; };
    if[n >= 10 && mem_eq[rel, 10, "std/script", 10] == 1] { return CAP_FS | CAP_PROC | CAP_ENV; };
    if[n >= 7 && mem_eq[rel, 7, "std/net", 7] == 1] { return CAP_NET; };
    if[n >= 8 && mem_eq[rel, 8, "std/http", 8] == 1] { return CAP_NET; };
    if[n >= 8 && mem_eq[rel, 8, "std/time", 8] == 1] { return CAP_TIME; };
    if[n >= 10 && mem_eq[rel, 10, "std/thread", 10] == 1] { return CAP_THREAD; };
    if[n >= 8 && mem_eq[rel, 8, "std/sync", 8] == 1] { return CAP_THREAD; };
    if[n >= 12 && mem_eq[rel, 12, "std/platform", 12] == 1] { return CAP_UNSAFE; };
    return 0;
}

func report_cap[c: i64, what_text: cstr, src: i64, pos: i64] {
    if[(G_caps_seen & c) != 0] {
        return;
    };
    set G_caps_seen = G_caps_seen | c;
    expr b          = buf_new[160];
    buf_cstr[b, what_text];
    buf_cstr[b, " needs the '"];
    buf_cstr[b, cap_name[c]];
    buf_cstr[b, "' capability, which this script does not have: add it to caps[...] (sigscript-syntax 2.5)"];
    expr code: cstr = "S115";
    if[c == CAP_FFI || c == CAP_UNSAFE] {
        zork_report[PH_SEMANTIC, "S116", cstr_at[buf_cstr_copy[b]], src, pos];
        return;
    };
    zork_report[PH_SEMANTIC, code, cstr_at[buf_cstr_copy[b]], src, pos];
}

// a use[...] (node u, at src/pos) of module rel from the file importer
export func script_note_use[rel: i64, importer: i64, src: i64, pos: i64] {
    if[G_caps_on == 0] {
        return;
    };
    // std's own imports need nothing
    expr lib = drv_libdir[];
    expr ln  = cstr_len[lib];
    if[ln > 0 && cstr_len[cstr_at[importer]] > ln && mem_eq[importer, ln, lib, ln] == 1] {
        return;
    };
    if[cstr_len[cstr_at[importer]] > 9 && mem_eq[importer, 9, "sigma/lib", 9] == 1] {
        return;
    };
    expr need = cap_of_std[rel] & ~G_caps;
    expr b    = buf_new[64];
    buf_cstr[b, "Importing "];
    buf_cstr[b, cstr_at[rel]];
    mut c: i64 = 1;
    limit[c <= CAP_UNSAFE][c = c << 1] {
        if[(need & c) != 0] {
            report_cap[c, cstr_at[buf_cstr_copy[b]], src, pos];
        };
    };
}

// the script's own text: @unsafe needs unsafe; foreign, @asm and @sigil ffi
export func script_check_tokens[toks: i64, n: i64, src: i64] {
    if[G_caps_on == 0] {
        return;
    };
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr t   = toks +% i *% TOK_SIZE;
        expr k   = as_tok[t].kind;
        expr p   = tok_txt[t];
        expr l   = as_tok[t].len;
        expr pos = tok_pos[t];
        if[k == KW_UNSAFE && (G_caps & CAP_UNSAFE) == 0] {
            report_cap[CAP_UNSAFE, "@unsafe code", src, pos];
        } elif[k == KW_FOREIGN && (G_caps & CAP_FFI) == 0] {
            report_cap[CAP_FFI, "A foreign block", src, pos];
        } elif[k == T_ATNAME && (G_caps & CAP_FFI) == 0 && (range_is[p, l, "@asm"] == 1 || range_is[p, l, "@sigil"] == 1)] {
            report_cap[CAP_FFI, "An @asm or @sigil body", src, pos];
        };
    };
}
