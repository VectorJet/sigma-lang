/*
 * features/zork/check — Zork as a language feature (book 23.21).
 *
 * Declarations, written before an item or on their own:
 *   @zork domain["GFX", "Graphics"];                 codes GFX... print [Zork][Graphics]
 *   @zork code["GFX001", error, "Sprite is too large", "4.2"];
 *   @zork explain["GFX001", why, "A sprite is at most 64 by 64 pixels."];
 *   @zork explain["GFX001", fix, "Split it into tiles.", "tiles"];   (reason key)
 *   @zork explain["GFX001", step, "{&split} the sprite into tiles"];  steps join into one fix
 *   @zork idiom["glBegin", "Sigma has no immediate mode.", "Build a mesh."];
 *   @zork noun["Sprite", "sprite", "a bitmap the hardware draws"];  what Zork calls a type
 *   @zork frame["draw a sprite", at = "where to draw it"];  on the next function:
 *                                                        its verb and its parameters' roles
 *   @zork deprecated["Use gfx::draw instead.", "4.3"];   on the next function
 *   @zork misuse[case, why, fix, try, section];          on the next function
 * A raise, at compile time:
 *   @zork[error, "GFX001", "Sprite is 80 pixels wide", why = "...", fix = "...",
 *         try = "...", note = "...", book = "4.2"]
 *
 * Each module's declarations join Zork's tables when sema adds the module, so
 * a library's .sigi (which carries them) gives its importers the same codes,
 * banners and explanations. A raise is reported when the compiler checks it,
 * as @compileLog prints: in a comptime function, a generic instance or any
 * code the checker reaches.
 */

// a string literal's text, unescaped (\n \t \" \\), as a C string; 0 when n
// is not a string literal
use[AK_ZORK, F_COMPTIME from defs];
use[N_APPLY, N_ATTR, N_BIND, N_CONST, N_IDENT, N_NAMEDARG, N_PARAM, N_STR from syntax];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_int,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_cstr_of,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_c,
    node_con,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_set_f,
    node_set_next,
    node_src,
    from node
];
use[as_sym, sym_some from records];
use[zork_shown_path, zork_source_iface, zork_source_path from sigma::zork::sources];
use[
    ctx_diag_decl,
    ctx_diag_symbol,
    ctx_diag_symbol_len,
    zork_decl,
    zork_fix,
    zork_note,
    zork_ref,
    zork_role,
    zork_symbol,
    zork_try,
    zork_verb,
    zork_why,
    from sigma::zork::context
];
use[
    zork_cat_add,
    zork_cat_find,
    zork_cat_title,
    zork_dom_add,
    zork_dom_known,
    zork_idm_add,
    zork_noun_add,
    zork_noun_find,
    zork_noun_text,
    zork_schema_add,
    zork_tpl_add,
    zork_tpl_code,
    zork_tpl_count,
    zork_tpl_kind,
    zork_tpl_reason,
    zork_tpl_text,
    from sigma::zork::tables
];
use[zork_article from sigma::zork::grammar];
use[zork_is_warning from sigma::zork::zork];
use[sd_a from sigma::zork::sigdecl::model];
use[sd_from_item from sigma::zork::sigdecl::build];
use[sd_explain from sigma::zork::sigdecl::explain];
use[ty_void from sigma::compiler::infrastructure::types::database];
use[lookup from sigma::compiler::infrastructure::types::scope];
use[msg_name, sem_err, sem_err_any, sem_warn from sigma::compiler::infrastructure::sema::report];
use[gget_G_fn from sigma::compiler::core::hooks];
use[program_items from sigma::compiler::features::declarations::ast];

export func zl_str[n: i64] return[i64] {
    if[n == 0 || node_kind[n] != N_STR] {
        return 0;
    };
    expr p   = node_a[n];
    expr len = node_b[n];
    if[len < 2] {
        return 0;
    };
    expr b     = buf_new[len];
    mut i: i64 = 1;
    limit[i < len -% 1][i +%= 1] {
        expr c = byte_of[p +% i];
        if[c == 92 && i +% 1 < len -% 1] {
            set i +%= 1;
            expr e = byte_of[p +% i];
            if[e == 110] {
                buf_byte[b, 10];
            } elif[e == 116] {
                buf_byte[b, 9];
            } else {
                buf_byte[b, e];
            };
        } else {
            buf_byte[b, c];
        };
    };
    return buf_cstr_copy[b];
}

// an identifier argument's name as a C string, or 0
func zl_word[n: i64] return[i64] {
    if[n == 0 || node_kind[n] != N_IDENT] {
        return 0;
    };
    return fe_cstr_of[node_a[n], node_b[n]];
}

// the k-th positional argument (0-based), skipping named ones, or 0
func zl_arg[args: i64, k: i64] return[i64] {
    mut i: i64  = 0;
    mut it: i64 = args;
    limit[it != 0] {
        if[node_kind[it] != N_NAMEDARG] {
            if[i == k] {
                return it;
            };
            set i +%= 1;
        };
        set it = node_next[it];
    };
    return 0;
}

// the value of the named argument `name = v`, or 0
func zl_named[args: i64, name_text: cstr] return[i64] {
    expr name: cstr = name_text;
    mut it: i64     = args;
    limit[it != 0] {
        if[node_kind[it] == N_NAMEDARG && range_is[node_a[it], node_b[it], name] == 1] {
            return node_c[it];
        };
        set it = node_next[it];
    };
    return 0;
}

// is the attribute an @zork / #[zork] declaration with rule `form[...]`?
export func zl_is_form[at: i64, form_text: cstr] return[i64] {
    if[at == 0 || node_kind[at] != N_ATTR || range_is[node_a[at], node_b[at], "zork"] == 0] {
        return 0;
    };
    expr rule = node_c[at];
    if[rule == 0 || node_kind[rule] != N_APPLY] {
        return 0;
    };
    expr callee = node_a[rule];
    if[callee == 0 || node_kind[callee] != N_IDENT || range_is[node_a[callee], node_b[callee], form_text] == 0] {
        return 0;
    };
    return 1;
}

func zl_bad[n: i64, msg_text: cstr] {
    zork_ref["23.21"];
    sem_err["S103", n, msg_text];
}

// a code: one or more capital letters, then digits ("GFX001", "S009")
func zl_code_ok[c: i64] return[i64] {
    expr n     = cstr_len[cstr_at[c]];
    mut i: i64 = 0;
    limit[i < n && byte_of[c +% i] >= 65 && byte_of[c +% i] <= 90][i +%= 1] {
    };
    if[i == 0 || i == n] {
        return 0;
    };
    limit[i < n][i +%= 1] {
        if[byte_of[c +% i] < 48 || byte_of[c +% i] > 57] {
            return 0;
        };
    };
    return 1;
}

// apply one declaration attribute to Zork's tables
func zl_declare[at: i64] {
    expr rule = node_c[at];
    if[rule == 0 || node_kind[rule] != N_APPLY || node_a[rule] == 0 || node_kind[node_a[rule]] != N_IDENT] {
        zl_bad[at, "@zork takes a form: domain, code, explain, idiom, noun, frame, schema, deprecated or misuse"];
        return;
    };
    expr args = node_b[rule];
    if[zl_is_form[at, "misuse"] == 1 || zl_is_form[at, "deprecated"] == 1] {
        // read where the function is called (zl_call, features/io/library)
        if[zl_str[zl_arg[args, 0]] == 0] {
            zl_bad[at, "@zork deprecated[...] / misuse[...] start with a string"];
        };
        return;
    };
    if[zl_is_form[at, "frame"] == 1] {
        // read where the function is called (zork_lang_frame)
        if[zl_str[zl_arg[args, 0]] == 0] {
            zl_bad[at, "@zork frame[verb, param = role, ...] starts with the verb phrase, a string"];
        };
        return;
    };
    if[zl_is_form[at, "noun"] == 1] {
        expr ty        = zl_str[zl_arg[args, 0]];
        expr text      = zl_str[zl_arg[args, 1]];
        mut gloss: i64 = zl_str[zl_arg[args, 2]];
        expr nmark     = zl_word[zl_arg[args, 3]];
        if[ty == 0 || text == 0 || cstr_len[cstr_at[ty]] == 0 || cstr_len[cstr_at[text]] == 0] {
            zl_bad[at, "@zork noun[type, noun, gloss, plural] takes the type and its noun as strings"];
            return;
        };
        mut plural: i64 = 0;
        if[nmark != 0] {
            if[cstr_eq[nmark, "plural"] == 0] {
                zl_bad[at, "The last argument of @zork noun is plural, or nothing"];
                return;
            };
            set plural = 1;
        };
        if[gloss != 0 && cstr_len[cstr_at[gloss]] == 0] {
            set gloss = 0;
        };
        zork_noun_add[ty, text, gloss, plural];
        return;
    };
    if[zl_is_form[at, "schema"] == 1] {
        // @zork schema[NAME, PART, ...]: every argument a string
        expr parts  = fe_alloc[32 *% 8];
        mut np: i64 = 0;
        expr nm     = zl_str[zl_arg[args, 0]];
        mut k: i64  = 1;
        limit[zl_arg[args, k] != 0 && np < 32][k +%= 1] {
            expr part = zl_str[zl_arg[args, k]];
            if[part == 0 || cstr_len[cstr_at[part]] == 0] {
                zl_bad[at, "@zork schema[name, part, ...] takes its name and parts as strings"];
                return;
            };
            @unsafe {
                set deref[bitcast[parts +% np *% 8, rawptr], i64] = part;
            };
            set np +%= 1;
        };
        if[nm == 0 || cstr_len[cstr_at[nm]] == 0 || np == 0] {
            zl_bad[at, "@zork schema[name, part, ...] takes its name and at least one part, as strings"];
            return;
        };
        zork_schema_add[nm, parts, np];
        return;
    };
    if[zl_is_form[at, "domain"] == 1] {
        expr pre: cstr = cstr_at[zl_str[zl_arg[args, 0]]];
        expr ban: cstr = cstr_at[zl_str[zl_arg[args, 1]]];
        if[pre == null || ban == null || cstr_len[pre] == 0] {
            zl_bad[at, "@zork domain[prefix, banner] takes two strings"];
            return;
        };
        if[zork_dom_known[cstr_addr[pre]] == 0] {
            zork_dom_add[pre, ban];
        };
        return;
    };
    if[zl_is_form[at, "code"] == 1] {
        expr code     = zl_str[zl_arg[args, 0]];
        expr sev      = zl_word[zl_arg[args, 1]];
        expr title    = zl_str[zl_arg[args, 2]];
        mut refs: i64 = zl_str[zl_arg[args, 3]];
        if[code == 0 || sev == 0 || title == 0] {
            zl_bad[
                at,
                "@zork code[CODE, error|warning, title, sections] takes a string, a severity and a title",
            ];
            return;
        };
        if[zl_code_ok[code] == 0] {
            zl_bad[at, "A Zork code is capital letters and then digits, as GFX001"];
            return;
        };
        mut sl: i64 = 0;
        if[cstr_eq[sev, "error"] == 1] {
            set sl = cstr_addr["e"];
        } elif[cstr_eq[sev, "warning"] == 1] {
            set sl = cstr_addr["w"];
        } elif[cstr_eq[sev, "fatal"] == 1] {
            // the compiler's own internal errors and retired codes (std::zork::catalog)
            set sl = cstr_addr["f"];
        } elif[cstr_eq[sev, "retired"] == 1] {
            set sl = cstr_addr["r"];
        } else {
            zl_bad[at, "A Zork code's severity is error or warning"];
            return;
        };
        if[refs != 0 && cstr_len[cstr_at[refs]] == 0] {
            set refs = 0;
        };
        expr have = zork_cat_find[code];
        if[have >= 0] {
            // the same code twice (a module and its interface, or two imports
            // of one library) is one code; a different title is a clash
            if[cstr_eq[zork_cat_title[have], cstr_at[title]] == 0] {
                zork_ref["23.21"];
                sem_err[
                    "S104",
                    at,
                    msg_name[
                        "Zork code '",
                        code,
                        cstr_len[cstr_at[code]],
                        "' is already declared with another title",
                    ],
                ];
            };
            return;
        };
        zork_cat_add[code, sl, refs, title];
        return;
    };
    if[zl_is_form[at, "explain"] == 1] {
        expr code   = zl_str[zl_arg[args, 0]];
        expr kind   = zl_word[zl_arg[args, 1]];
        expr text   = zl_str[zl_arg[args, 2]];
        expr reason = zl_str[zl_arg[args, 3]];
        if[code == 0 || kind == 0 || text == 0 || (cstr_eq[kind, "why"] == 0 && cstr_eq[kind, "fix"] == 0 && cstr_eq[kind, "step"] == 0 && cstr_eq[kind, "fact"] == 0 && cstr_eq[kind, "see"] == 0)] {
            zl_bad[
                at,
                "@zork explain[CODE, why|fix|step|fact|see, text] takes a code, why, fix, step, fact or see, and the text",
            ];
            return;
        };
        if[zl_tpl_has[code, reason, kind, text] == 0] {
            zork_tpl_add[code, reason, kind, text];
        };
        return;
    };
    if[zl_is_form[at, "idiom"] == 1] {
        expr pat = zl_str[zl_arg[args, 0]];
        expr why = zl_str[zl_arg[args, 1]];
        expr fix = zl_str[zl_arg[args, 2]];
        if[pat == 0 || why == 0 || fix == 0] {
            zl_bad[at, "@zork idiom[pattern, why, fix] takes three strings"];
            return;
        };
        zork_idm_add[pat, why, fix];
        return;
    };
    zl_bad[at, "Unknown @zork form: use domain, code, explain, idiom, noun, frame, schema, deprecated or misuse"];
}

// is this template already in the table (a module read twice)?
func zl_tpl_has[code: i64, reason: i64, kind: i64, text: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], cstr_at[code]] == 1 && cstr_eq[zork_tpl_kind[i], cstr_at[kind]] == 1 && cstr_eq[zork_tpl_text[i], cstr_at[text]] == 1] {
            expr r = zork_tpl_reason[i];
            if[(r == 0 && reason == 0) || (r != 0 && reason != 0 && cstr_eq[r, cstr_at[reason]] == 1)] {
                return 1;
            };
        };
    };
    return 0;
}

// a module's Zork declarations join the tables (sema_add_module): top-level
// attributes, and those attached to functions and store operations
export func zork_lang_module[prog: i64] {
    mut it: i64 = program_items[prog];
    limit[it != 0] {
        if[node_kind[it] == N_ATTR && range_is[node_a[it], node_b[it], "zork"] == 1] {
            zl_declare[it];
        };
        set it = node_next[it];
    };
}

// a call to fn_decl at node n: its @zork deprecated[message, section]
export func zork_lang_call[n: i64, fn_decl: i64] {
    mut at: i64 = node_con[fn_decl];
    limit[at != 0] {
        if[zl_is_form[at, "deprecated"] == 1] {
            expr args      = node_b[node_c[at]];
            expr msg: cstr = cstr_at[zl_str[zl_arg[args, 0]]];
            expr sec: cstr = cstr_at[zl_str[zl_arg[args, 1]]];
            if[msg != null] {
                expr b = buf_new[128];
                buf_cstr[b, "'"];
                buf_mem[b, node_a[fn_decl], node_b[fn_decl]];
                buf_cstr[b, "' is deprecated"];
                zork_fix[msg];
                if[sec != null && cstr_len[sec] > 0] {
                    zork_ref[sec];
                } else {
                    zork_ref["23.21"];
                };
                zork_symbol[cstr_at[node_a[fn_decl]], node_b[fn_decl]];
                sem_warn["W042", n, cstr_at[buf_cstr_copy[b]]];
            };
            return;
        };
        set at = node_next[at];
    };
}

/*
 * a frame verb with {param} slots (a phrase @decl reads, book 23.22.3) as
 * Zork says it: each slot is the parameter's type noun with its article
 * ("place {s} at {x}" -> "place a sprite at x"), else the parameter's name
 */
func zl_frame_verb[fn_decl: i64, verb: i64] return[i64] {
    mut slots: i64 = 0;
    mut q: i64     = verb;
    limit[byte_of[q] != 0][q +%= 1] {
        if[byte_of[q] == '{' as i64] {
            set slots = 1;
        };
    };
    if[slots == 0] {
        return verb;
    };
    expr b = buf_new[64];
    set q  = verb;
    limit[byte_of[q] != 0] {
        if[byte_of[q] != '{' as i64] {
            buf_byte[b, byte_of[q]];
            set q +%= 1;
            continue;
        };
        mut e: i64 = q +% 1;
        limit[byte_of[e] != 0 && byte_of[e] != '}' as i64][e +%= 1] {};
        expr pp       = q +% 1;
        expr pn       = e -% q -% 1;
        mut said: i64 = 0;
        mut it: i64   = node_c[fn_decl];
        limit[it != 0 && said == 0] {
            if[node_kind[it] == N_PARAM && node_b[it] == pn && range_is[node_a[it], node_b[it], cstr_at[fe_cstr_of[pp, pn]]] == 1] {
                expr ty = node_c[it];
                if[ty != 0 && node_kind[ty] == N_IDENT] {
                    expr ni = zork_noun_find[fe_cstr_of[node_a[ty], node_b[ty]]];
                    if[ni >= 0] {
                        expr nt = zork_noun_text[ni];
                        buf_cstr[b, zork_article[cstr_addr[nt], cstr_len[nt]]];
                        buf_byte[b, 32];
                        buf_cstr[b, nt];
                        set said = 1;
                    };
                };
            };
            set it = node_next[it];
        };
        if[said == 0] {
            buf_mem[b, pp, pn];
        };
        set q = e;
        if[byte_of[q] == '}' as i64] {
            set q +%= 1;
        };
    };
    return buf_cstr_copy[b];
}

/*
 * a call to fn_decl, about to report its argument for parameter `param` (a
 * name range): the function's @zork frame[verb, param = role, ...] sets the
 * verb and that parameter's role in the report context
 */
export func zork_lang_frame[fn_decl: i64, pp: i64, pn: i64] {
    if[fn_decl == 0] {
        return;
    };
    mut at: i64 = node_con[fn_decl];
    limit[at != 0] {
        if[zl_is_form[at, "frame"] == 1] {
            expr args = node_b[node_c[at]];
            expr verb = zl_str[zl_arg[args, 0]];
            if[verb != 0] {
                zork_verb[zl_frame_verb[fn_decl, verb]];
            };
            mut it: i64 = args;
            limit[it != 0] {
                if[node_kind[it] == N_NAMEDARG && pp != 0 && node_b[it] == pn && range_is[node_a[it], node_b[it], cstr_at[fe_cstr_of[pp, pn]]] == 1] {
                    expr role = zl_str[node_c[it]];
                    if[role != 0] {
                        zork_role[role];
                    };
                };
                set it = node_next[it];
            };
            return;
        };
        set at = node_next[at];
    };
}

/*
 * @zork[severity, code, message, why = .., fix = .., try = .., note = ..,
 * book = ..]: checked now; reported now, or, inside a comptime function, when
 * compile-time evaluation reaches it (features/comptime/eval: AK_ZORK). The
 * expression is void.
 */
export func zork_lang_raise[n: i64, args: i64] return[i64] {
    if[zl_raise_ok[n, args] == 0] {
        return ty_void[];
    };
    expr fnd = gget_G_fn[];
    if[fnd != 0 && (node_flags[fnd] & F_COMPTIME) != 0] {
        node_set_f[n, AK_ZORK];
        return ty_void[];
    };
    zork_lang_raise_now[n, 0];
    return ty_void[];
}

// the raise's shape and code; 0 after reporting why it is not one
func zl_raise_ok[n: i64, args: i64] return[i64] {
    expr sev  = zl_word[zl_arg[args, 0]];
    expr code = zl_str[zl_arg[args, 1]];
    expr msg  = zl_str[zl_arg[args, 2]];
    if[sev == 0 || code == 0 || msg == 0 || (cstr_eq[sev, "error"] == 0 && cstr_eq[sev, "warning"] == 0)] {
        zl_bad[n, "@zork[error|warning, code, message] takes a severity, a code string and a message string"];
        return 0;
    };
    if[zork_cat_find[code] < 0] {
        zork_ref["23.21"];
        sem_err[
            "S104",
            n,
            msg_name["@zork raises '", code, cstr_len[cstr_at[code]], "', a code no @zork code[...] declares"],
        ];
        return 0;
    };
    if[cstr_eq[sev, "warning"] != zork_is_warning[code]] {
        // the severity is the code's: the word only says it again
        zl_bad[
            n,
            msg_name[
                "@zork raises '",
                code,
                cstr_len[cstr_at[code]],
                "' with a severity its @zork code[...] does not declare",
            ],
        ];
        return 0;
    };
    return 1;
}

// report the raise at n (already checked); 1 for a warning, 0 for an error.
// site: the call compile-time evaluation started from, or 0. The report goes
// there, the code the user wrote, with a note naming where the raise is.
export func zork_lang_raise_now[n: i64, site: i64] return[i64] {
    expr args       = node_b[n];
    expr code       = zl_str[zl_arg[args, 1]];
    expr msg: cstr  = cstr_at[zl_str[zl_arg[args, 2]]];
    expr why: cstr  = cstr_at[zl_str[zl_named[args, "why"]]];
    expr fix: cstr  = cstr_at[zl_str[zl_named[args, "fix"]]];
    expr tr         = zl_str[zl_named[args, "try"]];
    mut note: i64   = zl_str[zl_named[args, "note"]];
    expr book: cstr = cstr_at[zl_str[zl_named[args, "book"]]];
    if[why != null] { zork_why[why]; };
    if[fix != null] { zork_fix[fix]; };
    if[tr != 0] { zork_try[tr]; };
    mut at: i64 = n;
    if[site != 0 && site != n] {
        set at = site;
        if[note == 0] {
            expr nb = buf_new[96];
            buf_cstr[nb, "raised by @zork at "];
            buf_cstr[nb, zork_shown_path[zork_source_path[node_src[n]]]];
            if[zork_source_iface[node_src[n]] == 0] {
                // an interface's lines are not the library's: no line then
                buf_byte[nb, 58];
                buf_int[nb, node_pos[n] >> 24];
            };
            buf_cstr[nb, ", while this call ran at compile time"];
            set note = buf_cstr_copy[nb];
        };
    };
    if[note != 0] { zork_note[cstr_at[note]]; };
    if[book != null] { zork_ref[book]; };
    if[zork_is_warning[code] == 1] {
        sem_warn[cstr_at[code], at, msg];
        return 1;
    };
    sem_err_any[code, at, cstr_addr[msg]];
    return 0;
}

// ── sigdecl in reports (book 23.21.5) ───────────────────────────────────

// for the codes about a declared name (an immutable binding changed, a value
// of the wrong type stored in it), the `= decl:` row says what the name is:
// sigdecl's reading of the declaration the name resolves to
export func zork_lang_decl_row[code: i64] {
    if[cstr_addr[ctx_diag_decl[]] != 0 || ctx_diag_symbol[] == 0] {
        return;
    };
    if[cstr_eq[code, "S009"] == 0 && cstr_eq[code, "S011"] == 0] {
        return;
    };
    expr s = lookup[ctx_diag_symbol[], ctx_diag_symbol_len[], 0];
    if[!sym_some[s]] {
        return;
    };
    expr d = s.decl;
    if[d == 0] {
        return;
    };
    expr k = node_kind[d];
    if[k != N_BIND && k != N_PARAM && k != N_CONST] {
        return;
    };
    // a lone parameter: read it, not the rest of its list
    mut r: i64 = 0;
    if[k == N_PARAM] {
        expr nx = node_next[d];
        node_set_next[d, 0];
        set r = sd_from_item[d];
        node_set_next[d, nx];
    } else {
        set r = sd_from_item[d];
    };
    if[r == 0 || sd_a[r] == 0] {
        // no written type: nothing sigdecl can add to the report
        return;
    };
    expr b = buf_new[128];
    sd_explain[b, r];
    zork_decl[buf_cstr_copy[b]];
}
