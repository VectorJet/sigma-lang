// compiler/production/parser.sig — recursive-descent parser with a Pratt expression
// core (book 28.8), producing the AST of compiler/production/defs.sig.
//
//   parse_program(toks, ntoks, src_id, fragment) -> N_PROGRAM
//
// fragment = 1 accepts statements at the top level as well as
// declarations (the book's code samples are often bare statements).
//
// Shapes worth knowing:
//   - every postfix `X[...]` is one N_APPLY; the semantic pass decides
//     whether it is a call, an index, a store instance, a generic
//     instantiation, or a type application. Arguments are expressions or
//     `name = value` N_NAMEDARGs.
//   - types share node kinds with expressions (N_IDENT, N_APPLY, ...);
//     parse_type adds the type-only forms: *T, own T, func[...] return[R],
//     T!E (N_BINARY with T_BANG), A | B (N_TYPEUNION).
//   - declarations this parser does not model yet (constraint, interface,
//     timeline, predicate, defaults, ...) become N_OPAQUE: their tokens
//     are skipped as a balanced unit, so the rest of the file still parses.
//
// Errors: P001 syntax error (with what was expected and what was found),
// P002 unexpected end of file, P036 keyword used as an identifier. After
// an error the parser skips to the next `;` or `}` and continues.

declare op[parser_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

expr[G_pend_derive] = 0;  // derive[...] generators waiting for the next store

expr[G_attr_flags] = 0;   // #[...] flags waiting for the next function

expr[G_toks] = 0;
expr[G_ntoks] = 0;
expr[G_pos] = 0;
expr[G_psrc] = 0;
expr[G_frag] = 0;
expr[G_inbuild] = 0;   // inside a build body: `name = value;` is a property
expr[G_buildfile] = 0; // parsing a build file (sigc --build): properties anywhere
expr[G_last_err] = 0 - 1;    // token index of the last error (avoids cascades)

// ── tokens ──────────────────────────────────────────────────────────────

declare func[tok_at(i[int])] return[ptr] {
    if[i >= G_ntoks] {
        return G_toks + (G_ntoks - 1) * TOK_SIZE;
    };
    return G_toks + i * TOK_SIZE;
}

declare func[cur_tok()] return[ptr] {
    return tok_at[G_pos];
}

declare func[cur_kind()] return[int] {
    return qword[tok_at[G_pos]];
}

declare func[peek_kind(k[int])] return[int] {
    return qword[tok_at[G_pos + k]];
}

declare func[advance()] return[ptr] {
    expr[t] = tok_at[G_pos];
    if[qword[t] != T_EOF] {
        op set[G_pos] += 1;
    };
    return t;
}

declare func[accept(kind[int])] return[int] {
    if[cur_kind[] == kind] {
        eval advance[];
        return 1;
    };
    return 0;
}

// the current token is an identifier spelled s
declare func[at_word(s[ptr])] return[int] {
    expr[t] = cur_tok[];
    if[qword[t] == T_IDENT && range_is[qword[t + 8], qword[t + 16], s] == 1] {
        return 1;
    };
    return 0;
}

declare func[kind_desc(kind[int])] return[ptr] {
    if[kind == T_EOF] { return "end of file"; };
    if[kind == T_IDENT] { return "an identifier"; };
    if[kind == T_LBRACK] { return "'['"; };
    if[kind == T_RBRACK] { return "']'"; };
    if[kind == T_LBRACE] { return "'{'"; };
    if[kind == T_RBRACE] { return "'}'"; };
    if[kind == T_LPAREN] { return "'('"; };
    if[kind == T_RPAREN] { return "')'"; };
    if[kind == T_SEMI] { return "';'"; };
    if[kind == T_COMMA] { return "','"; };
    if[kind == T_COLON] { return "':'"; };
    if[kind == T_EQ] { return "'='"; };
    if[kind == T_FATARROW] { return "'=>'"; };
    if[kind == T_ARROW] { return "'->'"; };
    return "a token";
}

// parse_error(msg): report at the current token, once per position
declare func[parse_error(msg[ptr])] return[void] {
    if[G_pos == G_last_err] {
        return;
    };
    op set[G_last_err] = G_pos;
    expr[t] = cur_tok[];
    expr[b] = buf_new[128];
    if[qword[t] == T_EOF] {
        eval buf_cstr[b, "Unexpected end of file: "];
        eval buf_cstr[b, msg];
        eval diag_report[PH_PARSE, "P002", buf_cstr_copy[b], G_psrc, qword[t + 24]];
        return;
    };
    eval buf_cstr[b, "Syntax error: "];
    eval buf_cstr[b, msg];
    eval buf_cstr[b, ", found '"];
    eval buf_mem[b, qword[t + 8], qword[t + 16]];
    eval buf_cstr[b, "'"];
    eval diag_report[PH_PARSE, "P001", buf_cstr_copy[b], G_psrc, qword[t + 24]];
}

declare func[expect(kind[int], what[ptr])] return[int] {
    if[cur_kind[] == kind] {
        eval advance[];
        return 1;
    };
    expr[b] = buf_new[64];
    eval buf_cstr[b, "expected "];
    eval buf_cstr[b, what];
    eval parse_error[buf_cstr_copy[b]];
    return 0;
}

// expect_ident() -> the identifier token, or 0 (P036 for a keyword)
declare func[expect_ident(what[ptr])] return[ptr] {
    expr[t] = cur_tok[];
    if[qword[t] == T_IDENT] {
        eval advance[];
        return t;
    };
    if[qword[t] >= KW_BASE && qword[t] <= KW_LAST] {
        if[G_pos != G_last_err] {
            op set[G_last_err] = G_pos;
            expr[b] = buf_new[64];
            eval buf_cstr[b, "Reserved keyword '"];
            eval buf_mem[b, qword[t + 8], qword[t + 16]];
            eval buf_cstr[b, "' used as an identifier (book Appendix B lists the reserved words)"];
            eval diag_report[PH_PARSE, "P036", buf_cstr_copy[b], G_psrc, qword[t + 24]];
        };
        eval advance[];
        return t;
    };
    expr[b] = buf_new[64];
    eval buf_cstr[b, "expected "];
    eval buf_cstr[b, what];
    eval parse_error[buf_cstr_copy[b]];
    return 0;
}

// skip to just after the next ';' at depth 0, or to a '}' that closes the
// enclosing block (not consumed), or EOF
declare func[sync_stmt()] return[void] {
    mut expr[depth] = 0;
    limit[][][] {
        expr[k] = cur_kind[];
        if[k == T_EOF] {
            return;
        };
        if[k == T_LBRACE || k == T_LBRACK || k == T_LPAREN] {
            op set[depth] += 1;
        } elif[k == T_RBRACE || k == T_RBRACK || k == T_RPAREN] {
            if[depth == 0] {
                return;
            };
            op set[depth] -= 1;
            if[depth == 0 && k == T_RBRACE] {
                eval advance[];
                eval accept[T_SEMI];
                return;
            };
        } elif[k == T_SEMI && depth == 0] {
            eval advance[];
            return;
        };
        eval advance[];
    };
}

// ── nodes ───────────────────────────────────────────────────────────────

declare func[node_at(kind[int], t[ptr])] return[ptr] {
    expr[n] = fe_alloc[NODE_SIZE];
    op set[qword[n]] = kind;
    op set[qword[n + NPOS]] = qword[t + 24];
    op set[qword[n + NSRC]] = G_psrc;
    return n;
}

// a node whose (a, b) is the token's text
declare func[node_text(kind[int], t[ptr])] return[ptr] {
    expr[n] = node_at[kind, t];
    op set[qword[n + NA]] = qword[t + 8];
    op set[qword[n + NB]] = qword[t + 16];
    return n;
}

// append n to the list whose head is at the qword hp; tail is tracked by
// walking (lists are short)
declare func[list_append(hp[ptr], n[ptr])] return[void] {
    if[n == 0] {
        return;
    };
    if[qword[hp] == 0] {
        op set[qword[hp]] = n;
        return;
    };
    mut expr[x] = qword[hp];
    limit[][qword[x + NNEXT] != 0][] {
        op set[x] = qword[x + NNEXT];
    };
    op set[qword[x + NNEXT]] = n;
}

// list_append for a loop building one long list: tail is the list's last
// node from the previous push (0 at first), and the new last is returned
declare func[list_push(hp[ptr], tail[ptr], n[ptr])] return[ptr] {
    if[n == 0] {
        return tail;
    };
    if[tail == 0] {
        eval list_append[hp, n];
    } else {
        op set[qword[tail + NNEXT]] = n;
    };
    mut expr[x] = n;
    limit[][qword[x + NNEXT] != 0][] {
        op set[x] = qword[x + NNEXT];
    };
    return x;
}

// ── entry ───────────────────────────────────────────────────────────────

declare func[parse_program(toks[ptr], ntoks[int], src[int], fragment[int])] return[ptr] {
    op set[G_toks] = toks;
    op set[G_ntoks] = ntoks;
    op set[G_pos] = 0;
    op set[G_psrc] = src;
    op set[G_frag] = fragment;
    op set[G_last_err] = 0 - 1;
    expr[prog] = node_at[N_PROGRAM, toks];
    expr[head] = fe_alloc[8];
    expr[pending] = fe_alloc[8];
    mut expr[tail] = 0;
    limit[][cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        expr[item] = parse_item[];
        if[item != 0] {
            // the item's tokens, for module interfaces (book 18.12)
            op set[qword[item + NSPANT]] = G_toks;
            op set[qword[item + NSPAN0]] = before;
            op set[qword[item + NSPAN1]] = G_pos;
        };
        eval attach_contracts[pending, item];
        op set[tail] = list_push[head, tail, item];
        if[G_pos == before] {
            // no progress: report and skip a token
            eval parse_error["expected a declaration"];
            eval advance[];
        };
    };
    op set[qword[prog + NA]] = qword[head];
    eval apply_defaults[prog];
    return prog;
}

// modifiers before a declaration -> F_* flags
declare func[parse_modifiers()] return[int] {
    mut expr[f] = 0;
    limit[][][] {
        expr[k] = cur_kind[];
        if[k == KW_PUBLIC] {
            op set[f] = f | F_PUBLIC;
        } elif[k == KW_PRIVATE] {
            op set[f] = f | F_PRIVATE;
        } elif[k == KW_EXPORT] {
            op set[f] = f | F_EXPORT;
        } elif[k == KW_PURE] {
            op set[f] = f | F_PURE;
        } elif[k == KW_ISOLATED] {
            op set[f] = f | F_ISOLATED;
        } elif[k == KW_UNSAFE] {
            op set[f] = f | F_UNSAFE;
        } elif[k == T_IDENT && range_is[qword[cur_tok[] + 8], qword[cur_tok[] + 16], "internal"] == 1 && (peek_kind[1] == KW_FUNC || peek_kind[1] == KW_OP || peek_kind[1] == KW_UNSAFE || peek_kind[1] == KW_ISOLATED || peek_kind[1] == KW_PURE || peek_kind[1] == KW_READONLY || peek_kind[1] == KW_STORE || peek_kind[1] == KW_MUT)] {
            // internal: visible inside the declaring package only (book 18.7)
            op set[f] = f | F_INTERNAL;
        } elif[k == T_IDENT && (f & F_UNSAFE) != 0 && range_is[qword[cur_tok[] + 8], qword[cur_tok[] + 16], "contract_off"] == 1] {
            // unsafe contract_off: no contract checks (book 17.4)
            op set[f] = f | F_CONTRACT_OFF;
        } elif[k == KW_READONLY] {
            op set[f] = f | F_READONLY;
        } elif[k == KW_COMPTIME && peek_kind[1] == KW_FUNC] {
            op set[f] = f | F_COMPTIME;
        } elif[k == KW_EFFECT && peek_kind[1] == T_LBRACK] {
            // effect[state] / effect[io]: the stateful level (book 18.11)
            eval advance[];
            eval advance[];
            expr[ew] = cur_tok[];
            if[qword[ew] == T_IDENT && (range_is[qword[ew + 8], qword[ew + 16], "state"] == 1 || range_is[qword[ew + 8], qword[ew + 16], "io"] == 1)] {
                eval advance[];
            } else {
                eval parse_error["effect[...] takes state or io (book 18.11)"];
            };
            eval expect[T_RBRACK, "']'"];
            return f | F_EFFECT | parse_modifiers[];
        } else {
            return f;
        };
        eval advance[];
    };
    return f;
}

// skip one balanced [...] / (...) / {...} group starting at the current token
declare func[skip_balanced()] return[void] {
    expr[open] = cur_kind[];
    if[open != T_LBRACK && open != T_LPAREN && open != T_LBRACE] {
        return;
    };
    mut expr[depth] = 0;
    limit[][][] {
        expr[k] = cur_kind[];
        if[k == T_EOF] {
            eval parse_error["unclosed delimiter"];
            return;
        };
        if[k == T_LBRACE || k == T_LBRACK || k == T_LPAREN] {
            op set[depth] += 1;
        };
        if[k == T_RBRACE || k == T_RBRACK || k == T_RPAREN] {
            op set[depth] -= 1;
            if[depth == 0] {
                eval advance[];
                return;
            };
        };
        eval advance[];
    };
}

// an opaque declaration: keyword, then tokens up to a balanced body and an
// optional ';' (or a plain ';')
declare func[parse_opaque()] return[ptr] {
    expr[t] = cur_tok[];
    expr[n] = node_text[N_OPAQUE, t];
    op set[qword[n + NC]] = G_pos;
    limit[][][] {
        expr[k] = cur_kind[];
        if[k == T_EOF] {
            break;
        };
        if[k == T_SEMI] {
            eval advance[];
            break;
        };
        if[k == T_LBRACE] {
            eval skip_balanced[];
            eval accept[T_SEMI];
            break;
        };
        if[k == T_LBRACK || k == T_LPAREN] {
            eval skip_balanced[];
        } else {
            eval advance[];
        };
    };
    op set[qword[n + ND]] = G_pos - qword[n + NC];
    return n;
}

declare func[parse_item()] return[ptr] {
    expr[start] = cur_tok[];
    expr[k0] = cur_kind[];
    if[is_contract_word[] == 1] {
        // pre[...] / post[...] / inv[...] (book ch. 17)
        return parse_contract[];
    };
    if[k0 == T_IDENT && range_is[qword[start + 8], qword[start + 16], "zork"] == 1 && peek_kind[1] == T_IDENT && peek_kind[2] == T_IDENT && peek_kind[3] == T_LBRACE] {
        // zork handler Name { op handle[self: Name, e: Error] { ... } }
        // (book 23.9): a store whose handle op receives every runtime
        // panic; `handler` stands where `store` would
        eval advance[];
        expr[zt] = cur_tok[];
        if[range_is[qword[zt + 8], qword[zt + 16], "handler"] == 0] {
            eval parse_error["expected 'zork handler Name { ... }'"];
        };
        expr[zs] = parse_store[];
        op set[qword[zs + NFLAGS]] = qword[zs + NFLAGS] | F_ZORK;
        return zs;
    };
    if[k0 == T_IDENT && range_is[qword[start + 8], qword[start + 16], "build"] == 1 && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACE] {
        return parse_build[];
    };
    if[k0 == T_IDENT && range_is[qword[start + 8], qword[start + 16], "link"] == 1 && peek_kind[1] == T_LBRACE] {
        return parse_link[];
    };
    if[k0 == T_IDENT && range_is[qword[start + 8], qword[start + 16], "internc"] == 1 && peek_kind[1] == T_RAWBLOCK] {
        // internc { C source } (book 26.6)
        eval advance[];
        expr[raw] = advance[];
        expr[rn] = node_at[N_RAWBLOCK, start];
        op set[qword[rn + NA]] = node_text[N_ATNAME, start];
        op set[qword[rn + NB]] = qword[raw + 8];
        op set[qword[rn + NC]] = qword[raw + 16];
        eval accept[T_SEMI];
        return rn;
    };
    if[k0 == T_HASH] {
        // #[attribute]: its name in (a, b)
        expr[n] = node_at[N_ATTR, start];
        eval advance[];
        if[cur_kind[] == T_LBRACK && peek_kind[1] == T_IDENT] {
            expr[an] = G_toks + (G_pos + 1) * TOK_SIZE;
            op set[qword[n + NA]] = qword[an + 8];
            op set[qword[n + NB]] = qword[an + 16];
        };
        eval skip_balanced[];
        return n;
    };
    if[at_hook_name[] == 1] {
        // @before[main] func setup[] { ... } (book 18.3)
        expr[hooks] = fe_alloc[8];
        limit[][at_hook_name[] == 1][] {
            eval list_append[hooks, parse_hook_clause[]];
        };
        expr[hit] = parse_item[];
        if[hit != 0 && qword[hit] == N_FUNC] {
            mut expr[hc] = qword[hooks];
            limit[][hc != 0][] {
                expr[hnext] = qword[hc + NNEXT];
                op set[qword[hc + NNEXT]] = 0;
                eval list_append[hit + NCON, hc];
                op set[hc] = hnext;
            };
        } else {
            eval parse_error["an execution hook attaches to a function"];
        };
        return hit;
    };
    if[k0 == T_ATNAME && peek_kind[1] == T_LBRACK] {
        return parse_opaque[];
    };
    expr[flags] = parse_modifiers[];
    expr[k] = cur_kind[];
    mut expr[n] = 0;
    if[flags != 0 && is_contract_word[] == 1] {
        // unsafe contract_off / pure ... before pre[...]: for the function
        op set[G_attr_flags] = G_attr_flags | flags;
        return parse_contract[];
    };
    if[k == KW_FUNC] {
        op set[n] = parse_func[N_FUNC];
    } elif[k == KW_OP && G_frag == 0 && (peek_kind[1] != T_IDENT || peek_kind[2] == T_LBRACK)] {
        op set[n] = parse_func[N_OPDECL];
    } elif[G_frag == 0 && (k == KW_OP || k == KW_EVAL || k == KW_SET || k == KW_IF || k == KW_LIMIT || k == KW_OVER || k == KW_MATCH)] {
        // a top-level statement: module initialization in mixed mode (18.2.2)
        op set[n] = parse_stmt[];
    } elif[k == KW_OP && (peek_kind[2] == T_LBRACK) && peek_kind[1] == T_IDENT && looks_like_decl[] == 1] {
        op set[n] = parse_func[N_OPDECL];
    } elif[k == KW_STORE] {
        op set[n] = parse_store[];
    } elif[k == KW_CONST] {
        op set[n] = parse_const[];
    } elif[k == KW_TYPE] {
        op set[n] = parse_typedef[];
    } elif[k == KW_USE] {
        op set[n] = parse_use[];
    } elif[k == KW_MODE && peek_kind[1] == T_LBRACK] {
        expr[mt] = advance[];
        op set[n] = node_at[N_MODE, mt];
        eval expect[T_LBRACK, "'['"];
        expr[nm] = expect_ident["a mode name"];
        if[nm != 0] {
            op set[qword[n + NA]] = qword[nm + 8];
            op set[qword[n + NB]] = qword[nm + 16];
        };
        eval expect[T_RBRACK, "']'"];
        eval accept[T_SEMI];
    } elif[k == KW_ERRSET] {
        op set[n] = parse_errset[];
    } elif[k == KW_FOREIGN] {
        op set[n] = parse_foreign[];
    } elif[(k == KW_EXPR || k == KW_MUT) && G_frag == 0] {
        op set[n] = parse_bind[];
    } elif[k == KW_TIMELINE && peek_kind[1] == T_LBRACE && G_frag == 0] {
        // timeline { entries } (book 18.3)
        expr[tlt] = advance[];
        op set[n] = node_at[N_TIMELINE, tlt];
        op set[qword[n + NA]] = parse_block[];
        eval accept[T_SEMI];
    } elif[k == KW_DERIVE && peek_kind[1] == T_LBRACK && G_frag == 0] {
        // derive[G, ...] (book 22.8): generators for the next store
        expr[dt] = advance[];
        op set[n] = node_text[N_ATTR, dt];
        eval expect[T_LBRACK, "'['"];
        expr[dh] = fe_alloc[8];
        limit[][cur_kind[] == T_IDENT][] {
            eval list_append[dh, node_text[N_IDENT, advance[]]];
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        eval expect[T_RBRACK, "']'"];
        op set[qword[n + ND]] = qword[dh];
    } elif[(k == KW_PRED || k == KW_PREDICATE) && peek_kind[1] == T_IDENT && G_frag == 0] {
        op set[n] = parse_pred[];
    } elif[(k == KW_CONSTRAINT || k == KW_INTERFACE) && peek_kind[1] == T_IDENT && G_frag == 0] {
        // a constraint / interface (book 16.2.2, 17.13): a store body of
        // body-less ops, never a type of its own
        op set[n] = parse_store[];
        op set[qword[n]] = N_CONSTRAINT;
        if[k == KW_INTERFACE] {
            op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_IFACE;
        };
    } elif[k == KW_DEFAULTS && peek_kind[1] == T_LBRACK && G_frag == 0] {
        op set[n] = parse_defaults[];
    } elif[k == KW_CONSTRAINT || k == KW_INTERFACE || k == KW_TIMELINE || k == KW_PREDICATE || k == KW_DEFAULTS || k == KW_PRED || k == KW_DERIVE] {
        op set[n] = parse_opaque[];
    } elif[k == KW_COMPTIME && G_frag == 0] {
        expr[ct] = advance[];
        op set[n] = node_at[N_COMPTIME, ct];
        op set[qword[n + NA]] = parse_block[];
        eval accept[T_SEMI];
    } elif[G_frag == 1] {
        op set[n] = parse_stmt[];
    } else {
        eval parse_error["expected a declaration"];
        eval sync_stmt[];
        return 0;
    };
    if[n != 0] {
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | flags;
    };
    return n;
}

// `op name[...] ... {` at the top level of a fragment: a declaration when
// a '{' follows the parameter group(s) and return clause
declare func[looks_like_decl()] return[int] {
    mut expr[i] = G_pos + 2;
    mut expr[depth] = 0;
    limit[][i < G_ntoks][i += 1] {
        expr[k] = qword[tok_at[i]];
        if[k == T_LBRACK || k == T_LPAREN] {
            op set[depth] += 1;
        } elif[k == T_RBRACK || k == T_RPAREN] {
            op set[depth] -= 1;
        } elif[depth == 0] {
            if[k == T_LBRACE] {
                return 1;
            };
            if[k == T_EQ && qword[tok_at[i + 1]] == T_ATNAME] {
                return 1;
            };
            if[k != KW_RETURN] {
                return 0;
            };
        };
    };
    return 0;
}

// ── declarations ────────────────────────────────────────────────────────

// func name[generics]?[params] return[R]? { body }   (also op)
declare func[parse_func(kind[int])] return[ptr] {
    expr[k0] = G_pos;
    expr[kt] = advance[];
    expr[n] = node_at[kind, kt];
    op set[qword[n + NTOKS]] = G_toks;
    op set[qword[n + NTOKI]] = k0;
    op set[qword[n + NTOKN]] = G_ntoks;
    expr[nm] = expect_ident["a function name"];
    if[nm == 0] {
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    op set[qword[n + NPOS]] = qword[nm + 24];
    // a store op may be named with its store (op point.move[...])
    limit[][cur_kind[] == T_DOT && peek_kind[1] == T_IDENT][] {
        eval advance[];
        expr[more] = advance[];
        op set[qword[n + NB]] = qword[more + 8] + qword[more + 16] - qword[n + NA];
    };
    if[cur_kind[] != T_LBRACK] {
        eval expect[T_LBRACK, "'[' and the parameter list"];
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NC]] = parse_params[];
    if[cur_kind[] == T_LBRACK] {
        // two groups: the first was the generic list
        op set[qword[n + NF]] = qword[n + NC];
        op set[qword[n + NC]] = parse_params[];
    };
    if[kind == N_FUNC] {
        eval implicit_generics[n];
    };
    if[cur_kind[] == KW_RETURN] {
        eval advance[];
        if[expect[T_LBRACK, "'[' after return"] == 1] {
            if[cur_kind[] == T_IDENT && peek_kind[1] == T_COLON] {
                // a named result: return[out: float] (book 17.3)
                eval advance[];
                eval advance[];
            };
            op set[qword[n + ND]] = parse_type[1];
            eval expect[T_RBRACK, "']'"];
        };
    };
    // `-> before[f]` / `-> after[f]` execution hooks (book 18.3): kept in
    // the clause list as an N_ATTR naming the hook, c = the target
    if[cur_kind[] == T_ARROW && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACK] {
        eval advance[];
        eval list_append[n + NCON, parse_hook_clause[]];
    };
    limit[][at_hook_name[] == 1][] {
        // the @ spelling: func setup[] @before[main] { ... }
        eval list_append[n + NCON, parse_hook_clause[]];
    };
    if[cur_kind[] == T_ARROW] {
        eval advance[];
        limit[][cur_kind[] != T_LBRACE && cur_kind[] != T_SEMI && cur_kind[] != T_EOF][] {
            if[cur_kind[] == T_LBRACK || cur_kind[] == T_LPAREN] {
                eval skip_balanced[];
            } else {
                eval advance[];
            };
        };
    };
    // contracts: pre[...] / post[...] before the body (book ch. 17)
    limit[][is_contract_word[] == 1][] {
        eval list_append[n + NCON, parse_contract[]];
    };
    if[cur_kind[] == T_SEMI] {
        // body-less signature (foreign / interface member)
        eval advance[];
        return n;
    };
    if[cur_kind[] == T_EQ] {
        // op name[...] = @asm { ... }; (book 15.8) or = expression;
        expr[eqt] = advance[];
        expr[blk] = node_at[N_BLOCK, eqt];
        expr[st] = node_at[N_EXPRSTMT, eqt];
        op set[qword[st + NA]] = parse_expr[0];
        op set[qword[st + NFLAGS]] = F_NOSEMI;
        op set[qword[blk + NA]] = st;
        op set[qword[n + NE]] = blk;
        eval accept[T_SEMI];
        return n;
    };
    op set[qword[n + NE]] = parse_block[];
    eval accept[T_SEMI];
    return n;
}

// [name: mode? type, ...] or a generic list [T, U: num]
declare func[parse_params()] return[ptr] {
    expr[head] = fe_alloc[8];
    eval expect[T_LBRACK, "'['"];
    limit[][cur_kind[] != T_RBRACK && cur_kind[] != T_EOF][] {
        expr[t] = cur_tok[];
        expr[p] = node_at[N_PARAM, t];
        if[cur_kind[] == T_DOTDOT || (cur_kind[] == T_DOT)] {
            // variadic marker `...`
            limit[][cur_kind[] == T_DOT || cur_kind[] == T_DOTDOT][] {
                eval advance[];
            };
            op set[qword[p + NFLAGS]] = F_RAW;
        } else {
            if[cur_kind[] == KW_MUT] {
                eval advance[];
                op set[qword[p + NFLAGS]] = F_MUT;
            };
            expr[nm] = expect_ident["a parameter name"];
            if[nm == 0] {
                eval sync_to_bracket[];
                return qword[head];
            };
            op set[qword[p + NA]] = qword[nm + 8];
            op set[qword[p + NB]] = qword[nm + 16];
            if[accept[T_COLON] == 1] {
                expr[mk] = cur_kind[];
                if[mk == KW_NOESCAPE || mk == KW_INOUT] {
                    op set[qword[p + ND]] = mk;
                    eval advance[];
                };
                op set[qword[p + NC]] = parse_type[1];
                limit[][accept[T_PLUS] == 1][] {
                    // generic bounds: T: Comparable + Movable (all checked)
                    eval list_append[p + NCON, parse_type[0]];
                };
            };
        };
        eval list_append[head, p];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    eval expect[T_RBRACK, "']' to close the parameter list"];
    return qword[head];
}

declare func[sync_to_bracket()] return[void] {
    mut expr[depth] = 0;
    limit[][cur_kind[] != T_EOF][] {
        expr[k] = cur_kind[];
        if[k == T_LBRACK || k == T_LPAREN] {
            op set[depth] += 1;
        };
        if[k == T_RBRACK || k == T_RPAREN] {
            if[depth == 0] {
                eval advance[];
                return;
            };
            op set[depth] -= 1;
        };
        eval advance[];
    };
}

// store[constraint]? Name { members }
declare func[parse_store()] return[ptr] {
    expr[k0] = G_pos;
    expr[kt] = advance[];
    expr[n] = node_at[N_STORE, kt];
    op set[qword[n + NTOKS]] = G_toks;
    op set[qword[n + NTOKI]] = k0;
    op set[qword[n + NTOKN]] = G_ntoks;
    // #[packed] before the store is consumed here: attribute handling for
    // the store's members runs while its body is parsed
    if[(G_attr_flags & F_PACKED) != 0] {
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_PACKED;
        op set[G_attr_flags] = G_attr_flags ^ F_PACKED;
    };
    if[cur_kind[] == T_LBRACK] {
        eval advance[];
        limit[][cur_kind[] != T_RBRACK && cur_kind[] != T_EOF][] {
            if[at_word["packed"] == 1] {
                // packed is a layout modifier, not the store's constraint
                eval advance[];
                op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_PACKED;
            } elif[cur_kind[] == KW_UNION] {
                // store[union]: untagged fields at one offset (book 26.4.3)
                eval advance[];
                op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_UNION;
            } elif[qword[n + ND] == 0] {
                op set[qword[n + ND]] = parse_type[0];
            } elif[qword[n + NE] == 0] {
                // store[enum, i32]: an enum's declared backing width
                op set[qword[n + NE]] = parse_type[0];
            } else {
                // further constraint words (book 14.1)
                eval parse_type[0];
            };
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        eval expect[T_RBRACK, "']'"];
    };
    expr[nm] = expect_ident["a store name"];
    if[nm == 0] {
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    op set[qword[n + NPOS]] = qword[nm + 24];
    if[cur_kind[] == T_LBRACK] {
        // store box[T]: generic parameters
        op set[qword[n + NF]] = parse_params[];
    };
    if[expect[T_LBRACE, "'{'"] == 0] {
        eval sync_stmt[];
        return n;
    };
    expr[head] = fe_alloc[8];
    expr[mpending] = fe_alloc[8];
    limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        expr[m] = parse_member[];
        eval attach_contracts[mpending, m];
        eval list_append[head, m];
        if[G_pos == before] {
            eval parse_error["expected a field, variant, or op"];
            eval advance[];
        };
    };
    eval expect[T_RBRACE, "'}' to close the store"];
    eval accept[T_SEMI];
    op set[qword[n + NC]] = qword[head];
    eval store_invariants[n];
    return n;
}

declare func[parse_member()] return[ptr] {
    expr[flags] = parse_modifiers[];
    expr[k] = cur_kind[];
    mut expr[n] = 0;
    if[k == KW_OP] {
        op set[n] = parse_func[N_OPDECL];
    } elif[k == KW_FUNC] {
        op set[n] = parse_func[N_FUNC];
    } elif[k == KW_CONST] {
        op set[n] = parse_const[];
    } elif[k == T_HASH] {
        eval advance[];
        eval skip_balanced[];
        return 0;
    } elif[is_contract_word[] == 1] {
        op set[n] = parse_contract[];
    } elif[k == KW_MUT || (k == T_IDENT && peek_kind[1] == T_COLON)] {
        mut expr[mf] = 0;
        if[accept[KW_MUT] == 1] {
            op set[mf] = F_MUT;
        };
        expr[nm] = expect_ident["a field name"];
        if[nm == 0] {
            eval sync_stmt[];
            return 0;
        };
        op set[n] = node_text[N_FIELD, nm];
        // private / internal on a field restricts it to its module / package (book 18.7)
        op set[qword[n + NFLAGS]] = mf | (flags & (F_PRIVATE | F_INTERNAL));
        eval expect[T_COLON, "':' and the field type"];
        op set[qword[n + NC]] = parse_type[1];
        if[accept[T_EQ] == 1] {
            op set[qword[n + ND]] = parse_expr[0];
        };
        eval expect[T_SEMI, "';' after the field"];
    } elif[k == T_IDENT] {
        // variant: Name; or Name[T, ...]; (or Name = value;)
        expr[nm] = advance[];
        op set[n] = node_text[N_VARIANT, nm];
        if[cur_kind[] == T_LBRACK] {
            eval advance[];
            expr[head] = fe_alloc[8];
            limit[][cur_kind[] != T_RBRACK && cur_kind[] != T_EOF][] {
                if[cur_kind[] == T_IDENT && peek_kind[1] == T_COLON] {
                    // a named payload field: Name[at: str, n: i64]
                    expr[fnm] = advance[];
                    eval advance[];
                    expr[fp] = node_text[N_PARAM, fnm];
                    op set[qword[fp + NC]] = parse_type[1];
                    eval list_append[head, fp];
                } else {
                    eval list_append[head, parse_type[1]];
                };
                if[accept[T_COMMA] == 0] {
                    break;
                };
            };
            eval expect[T_RBRACK, "']'"];
            op set[qword[n + NC]] = qword[head];
        };
        if[accept[T_EQ] == 1] {
            op set[qword[n + ND]] = parse_expr[0];
        };
        eval accept[T_SEMI];
        eval accept[T_COMMA];
    } else {
        eval parse_error["expected a field, variant, or op"];
        eval sync_stmt[];
        return 0;
    };
    if[n != 0] {
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | flags;
    };
    return n;
}

// const name[: T] = value;
declare func[parse_const()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_CONST, kt];
    expr[nm] = expect_ident["a constant name"];
    if[nm == 0] {
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    op set[qword[n + NPOS]] = qword[nm + 24];
    if[accept[T_COLON] == 1] {
        op set[qword[n + NC]] = parse_type[1];
    };
    if[expect[T_EQ, "'=' and the value"] == 1] {
        op set[qword[n + ND]] = parse_expr[0];
    };
    if[expect[T_SEMI, "';' after the constant"] == 0] {
        eval sync_stmt[];
    };
    return n;
}

// [mut] expr name[: T] [= value];
declare func[parse_bind()] return[ptr] {
    expr[t0] = cur_tok[];
    mut expr[f] = 0;
    if[accept[KW_MUT] == 1] {
        op set[f] = F_MUT;
    };
    // `mut name` (current Sigma) or `mut expr name`; an immutable one needs expr
    if[f == F_MUT] {
        eval accept[KW_EXPR];
    } elif[expect[KW_EXPR, "'expr'"] == 0] {
        eval sync_stmt[];
        return 0;
    };
    expr[n] = node_at[N_BIND, t0];
    op set[qword[n + NFLAGS]] = f;
    expr[nm] = expect_ident["a binding name"];
    if[nm == 0] {
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    op set[qword[n + NPOS]] = qword[nm + 24];
    if[accept[T_COLON] == 1] {
        op set[qword[n + NC]] = parse_type[1];
    };
    if[accept[T_EQ] == 1] {
        op set[qword[n + ND]] = parse_expr[0];
    };
    if[expect[T_SEMI, "';' after the binding"] == 0] {
        eval sync_stmt[];
    };
    return n;
}

// type Name = T;
declare func[parse_typedef()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_TYPEDEF, kt];
    expr[nm] = expect_ident["a type name"];
    if[nm == 0] {
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    if[cur_kind[] == T_LBRACK] {
        op set[qword[n + NF]] = parse_params[];
    };
    if[expect[T_EQ, "'='"] == 1] {
        op set[qword[n + NC]] = parse_type[1];
    };
    if[expect[T_SEMI, "';'"] == 0] {
        eval sync_stmt[];
    };
    return n;
}

// A keyword is allowed in module-path position only. It remains reserved as
// a declaration, imported name or alias.
declare func[use_path_segment(what[ptr])] return[ptr] {
    expr[k] = cur_kind[];
    if[k == T_IDENT || (k >= KW_BASE && k <= KW_LAST)] {
        return advance[];
    };
    return expect_ident[what];
}

// use[a::b::c] / use[path as alias] / use[item, item from path as alias];
// a module path is separated by '::' only (book 18.5.1)
declare func[parse_use_path(path[ptr])] return[int] {
    limit[][][] {
        expr[nm] = use_path_segment["a module path"];
        if[nm == 0] {
            return 0;
        };
        eval list_append[path, node_text[N_IDENT, nm]];
        if[cur_kind[] == T_DOT] {
            eval parse_error["module paths are separated by '::', not '.' (write a::b)"];
            eval advance[];
        } elif[accept[T_DCOLON] == 0] {
            return 1;
        };
    };
    return 1;
}

declare func[parse_use()] return[ptr] {
    if[(peek_kind[1] == T_IDENT && peek_kind[2] == T_STR) || peek_kind[1] == T_STR] {
        return parse_use_header[];
    };
    expr[kt] = advance[];
    expr[n] = node_at[N_USE, kt];
    if[expect[T_LBRACK, "'['"] == 0] {
        eval sync_stmt[];
        return n;
    };
    expr[path] = fe_alloc[8];
    // a single identifier followed by ',' or 'from' starts an item list
    if[cur_kind[] == T_IDENT && (peek_kind[1] == T_COMMA || peek_kind[1] == KW_FROM)] {
        mut expr[nitems] = 0;
        limit[][][] {
            expr[it] = expect_ident["an imported name"];
            if[it == 0] {
                eval sync_stmt[];
                return n;
            };
            eval list_append[path, node_text[N_IDENT, it]];
            op set[nitems] = nitems + 1;
            if[accept[T_COMMA] == 0] {
                break;
            };
            // A trailing comma before `from` is the canonical split use form:
            // use[a, b,\n    from module].
            if[cur_kind[] == KW_FROM] {
                break;
            };
        };
        if[expect[KW_FROM, "'from'"] == 0] {
            eval sync_stmt[];
            return n;
        };
        op set[qword[n + ND]] = qword[path];
        op set[qword[path]] = 0;
        if[parse_use_path[path] == 0] {
            eval sync_stmt[];
            return n;
        };
        if[cur_kind[] == KW_AS && nitems > 1] {
            eval parse_error["'as' renames one imported name; write one use per alias"];
        };
    } elif[parse_use_path[path] == 0] {
        eval sync_stmt[];
        return n;
    };
    if[accept[KW_AS] == 1] {
        expr[al] = expect_ident["an alias"];
        if[al != 0] {
            op set[qword[n + NC]] = node_text[N_IDENT, al];
        };
    };
    op set[qword[n + NA]] = qword[path];
    eval expect[T_RBRACK, "']'"];
    eval accept[T_SEMI];
    eval use_c_module[n];
    return n;
}

// use[c::stdio] / use[c::sys::stat] (book 26.4.3): the C header stdio.h /
// sys/stat.h, imported like a Sigma module under its last segment; the
// driver makes the module from the header, so the use becomes a header use
declare func[use_c_module(n[ptr])] return[void] {
    expr[first] = qword[n + NA];
    if[first == 0 || range_is[qword[first + NA], qword[first + NB], "c"] == 0 || qword[first + NNEXT] == 0] {
        return;
    };
    expr[hb] = buf_new[32];
    mut expr[seg] = qword[first + NNEXT];
    mut expr[last] = first;
    limit[][seg != 0][] {
        if[buf_len[hb] > 0] {
            eval buf_byte[hb, 47];
        };
        eval buf_mem[hb, qword[seg + NA], qword[seg + NB]];
        op set[last] = seg;
        op set[seg] = qword[seg + NNEXT];
    };
    eval buf_cstr[hb, ".h"];
    op set[qword[n + NF]] = buf_cstr_copy[hb];
    op set[qword[n + NFLAGS]] = F_FOREIGN;
    op set[qword[last + NNEXT]] = 0;
    // the module name is read as a C string
    op set[qword[last + NA]] = fe_cstr_of[qword[last + NA], qword[last + NB]];
    op set[qword[n + NA]] = last;
}

// errset Name { A; B; }
declare func[parse_errset()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_ERRSET, kt];
    expr[nm] = expect_ident["an error set name"];
    if[nm != 0] {
        op set[qword[n + NA]] = qword[nm + 8];
        op set[qword[n + NB]] = qword[nm + 16];
    };
    if[accept[T_EQ] == 1] {
        // errset All = A + B + { C, D }; (book 23.2)
        limit[][cur_kind[] != T_SEMI && cur_kind[] != T_EOF][] {
            if[cur_kind[] == T_LBRACE] {
                eval skip_balanced[];
            } else {
                eval advance[];
            };
        };
        eval accept[T_SEMI];
        return n;
    };
    if[expect[T_LBRACE, "'{'"] == 0] {
        eval sync_stmt[];
        return n;
    };
    expr[head] = fe_alloc[8];
    limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
        expr[vn] = expect_ident["an error name"];
        if[vn == 0] {
            eval sync_stmt[];
        } else {
            eval list_append[head, node_text[N_VARIANT, vn]];
            if[cur_kind[] == T_LBRACK] {
                // Name[payload]: errset variants are tags (book 23.4.1)
                eval parse_error["errset variants carry no payload; for an error with context use a store[enum] as the error type (book 23.4.1), expected ';'"];
                eval skip_balanced[];
            };
            if[accept[T_SEMI] == 0] {
                eval accept[T_COMMA];
            };
        };
    };
    eval expect[T_RBRACE, "'}'"];
    eval accept[T_SEMI];
    op set[qword[n + NC]] = qword[head];
    return n;
}

// foreign "C" { func ...; }
declare func[parse_foreign()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_FOREIGN, kt];
    mut expr[abi_flags] = F_FOREIGN;
    if[cur_kind[] == T_STR] {
        expr[abit] = cur_tok[];
        if[range_is[qword[abit + 8], qword[abit + 16], "\"sigcc\""] == 1] {
            // functions an internc block defines (book 26.4.1)
            op set[abi_flags] = F_FOREIGN | F_INTERNC;
        };
        op set[qword[n + NA]] = node_text[N_STR, advance[]];
    };
    if[expect[T_LBRACE, "'{'"] == 0] {
        eval sync_stmt[];
        return n;
    };
    expr[head] = fe_alloc[8];
    limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        eval parse_modifiers[];
        if[cur_kind[] == KW_FUNC] {
            expr[f] = parse_func[N_FUNC];
            op set[qword[f + NFLAGS]] = qword[f + NFLAGS] | abi_flags;
            eval list_append[head, f];
        } elif[cur_kind[] == KW_EXPR] {
            // the C library's global variable (book 26.4.3)
            expr[g] = parse_bind[];
            if[g != 0] {
                op set[qword[g + NFLAGS]] = qword[g + NFLAGS] | abi_flags;
                eval list_append[head, g];
            };
        } else {
            eval list_append[head, parse_opaque[]];
        };
        if[G_pos == before] {
            eval advance[];
        };
    };
    eval expect[T_RBRACE, "'}'"];
    eval accept[T_SEMI];
    op set[qword[n + NC]] = qword[head];
    return n;
}

// ── build files (book 24.3-24.7) ───────────────────────────────────────

declare func[parse_set_buildfile(on[int])] return[void] {
    op set[G_buildfile] = on;
}

// build name { statements }: properties (name = value;), actions and any
// other statement; the build evaluator (project.sig) runs the body
declare func[parse_build()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_BUILD, t];
    expr[nm] = advance[];
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    expr[save] = G_inbuild;
    op set[G_inbuild] = 1;
    expr[b] = parse_block[];
    op set[G_inbuild] = save;
    op set[qword[n + NC]] = qword[b + NA];
    eval accept[T_SEMI];
    return n;
}

// name = value; (a keyword such as `size` or `mode` is a plain name here)
declare func[parse_prop()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_text[N_PROP, t];
    eval advance[];
    expr[vt] = cur_tok[];
    expr[k1] = peek_kind[1];
    if[qword[vt] >= KW_BASE && qword[vt] <= KW_LAST && qword[vt] != KW_TRUE && qword[vt] != KW_FALSE && qword[vt] != KW_NULL && (k1 == T_SEMI || k1 == T_RBRACE)] {
        eval advance[];
        op set[qword[n + NC]] = node_text[N_IDENT, vt];
    } else {
        op set[qword[n + NC]] = parse_expr[0];
    };
    if[expect[T_SEMI, "';' after the property"] == 0] {
        eval sync_stmt[];
    };
    return n;
}

// link { section ".text" address 0x100000; ... }
declare func[parse_link()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_LINK, t];
    eval expect[T_LBRACE, "'{'"];
    expr[head] = fe_alloc[8];
    limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        if[at_word["section"] == 1 && peek_kind[1] == T_STR] {
            expr[st] = advance[];
            expr[e] = node_at[N_LINKSEC, st];
            expr[nt] = advance[];
            op set[qword[e + NA]] = qword[nt + 8];
            op set[qword[e + NB]] = qword[nt + 16];
            if[at_word["address"] == 1] {
                eval advance[];
                op set[qword[e + NC]] = parse_expr[0];
            } else {
                eval parse_error["expected 'address' and the section's address"];
            };
            eval list_append[head, e];
            if[expect[T_SEMI, "';'"] == 0] {
                eval sync_stmt[];
            };
        } else {
            eval parse_error["expected a section entry: section NAME address N;"];
            eval sync_stmt[];
        };
        if[G_pos == before] {
            eval advance[];
        };
    };
    eval expect[T_RBRACE, "'}'"];
    eval accept[T_SEMI];
    op set[qword[n + NA]] = qword[head];
    return n;
}

// ── statements ──────────────────────────────────────────────────────────

// { statements }
declare func[parse_block()] return[ptr] {
    expr[t] = cur_tok[];
    expr[n] = node_at[N_BLOCK, t];
    if[expect[T_LBRACE, "'{'"] == 0] {
        return n;
    };
    expr[head] = fe_alloc[8];
    mut expr[tail] = 0;
    limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        expr[s] = parse_stmt[];
        op set[tail] = list_push[head, tail, s];
        if[G_pos == before] {
            eval parse_error["expected a statement"];
            eval advance[];
        };
    };
    if[cur_kind[] == T_EOF] {
        eval diag_report[PH_PARSE, "P003", "Unclosed delimiter: this '{' is never closed", G_psrc, qword[t + 24]];
    } else {
        eval advance[];
    };
    op set[qword[n + NA]] = qword[head];
    return n;
}

declare func[parse_stmt()] return[ptr] {
    expr[t] = cur_tok[];
    expr[k] = qword[t];
    if[(G_inbuild == 1 || G_buildfile == 1) && (k == T_IDENT || (k >= KW_BASE && k <= KW_LAST)) && peek_kind[1] == T_EQ] {
        return parse_prop[];
    };
    if[(G_inbuild == 1 || G_buildfile == 1) && at_word["link"] == 1 && peek_kind[1] == T_LBRACE] {
        return parse_link[];
    };
    if[k == T_LBRACE] {
        expr[b] = parse_block[];
        eval accept[T_SEMI];
        return b;
    };
    if[k == KW_UNSAFE && peek_kind[1] == T_LBRACE] {
        // unsafe { ... }: a lexically scoped unsafe boundary (book 5.15)
        eval advance[];
        expr[ub] = parse_block[];
        op set[qword[ub + NFLAGS]] = qword[ub + NFLAGS] | F_UNSAFE;
        eval accept[T_SEMI];
        return ub;
    };
    if[k == KW_EXPR || (k == KW_MUT && (peek_kind[1] == KW_EXPR || peek_kind[1] == T_IDENT))] {
        return parse_bind[];
    };
    if[k == KW_CONST] {
        return parse_const[];
    };
    if[k == KW_SET] {
        eval advance[];
        expr[n] = node_at[N_SET, t];
        op set[qword[n + NA]] = parse_expr[0];
        expr[ok] = cur_kind[];
        if[ok == T_EQ || (ok > T_ASSIGN_OFS && ok < T_ASSIGN_OFS + 80)] {
            eval advance[];
            op set[qword[n + NC]] = ok;
            op set[qword[n + NB]] = parse_expr[0];
        } else {
            eval parse_error["expected '=' or a compound assignment"];
        };
        if[expect[T_SEMI, "';' after the assignment"] == 0] {
            eval sync_stmt[];
        };
        return n;
    };
    if[k == KW_RETURN] {
        eval advance[];
        expr[n] = node_at[N_RETURN, t];
        if[cur_kind[] != T_SEMI && cur_kind[] != T_RBRACE] {
            op set[qword[n + NA]] = parse_expr[0];
        };
        if[expect[T_SEMI, "';' after return"] == 0] {
            eval sync_stmt[];
        };
        return n;
    };
    if[k == KW_BREAK] {
        eval advance[];
        eval expect[T_SEMI, "';' after break"];
        return node_at[N_BREAK, t];
    };
    if[k == KW_CONTINUE] {
        eval advance[];
        eval expect[T_SEMI, "';' after continue"];
        return node_at[N_CONTINUE, t];
    };
    if[k == KW_HALT] {
        eval advance[];
        eval expect[T_SEMI, "';' after halt"];
        return node_at[N_HALT, t];
    };
    if[k == KW_IF] {
        expr[n] = parse_if[];
        eval accept[T_SEMI];
        return n;
    };
    if[k == KW_GUARD] {
        return parse_guard[];
    };
    if[k == KW_LIMIT] {
        return parse_limit[];
    };
    if[k == KW_OVER] {
        return parse_over[];
    };
    if[k == KW_EVAL && peek_kind[1] != T_LBRACK] {
        eval advance[];
        expr[n] = node_at[N_EVAL, t];
        op set[qword[n + NA]] = parse_expr[0];
        if[expect[T_SEMI, "';' after eval"] == 0] {
            eval sync_stmt[];
        };
        return n;
    };
    if[k == KW_OP] {
        if[G_frag == 1 && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACK && looks_like_decl[] == 1] {
            return parse_func[N_OPDECL];
        };
        eval advance[];
        expr[n] = node_at[N_OPSTMT, t];
        op set[qword[n + NA]] = parse_expr[0];
        if[expect[T_SEMI, "';' after the op call"] == 0] {
            eval sync_stmt[];
        };
        return n;
    };
    if[k == KW_BASEKW && peek_kind[1] == T_LBRACK] {
        // base[n -> 0] { ... };
        eval advance[];
        expr[n] = node_at[N_BASE, t];
        eval advance[];
        op set[qword[n + NA]] = parse_expr[0];
        eval expect[T_ARROW, "'->'"];
        op set[qword[n + NB]] = parse_expr[0];
        eval expect[T_RBRACK, "']'"];
        op set[qword[n + NC]] = parse_block[];
        eval accept[T_SEMI];
        return n;
    };
    if[k == KW_COMPTIME && peek_kind[1] == T_LBRACE] {
        eval advance[];
        expr[n] = node_at[N_COMPTIME, t];
        op set[qword[n + NA]] = parse_block[];
        eval accept[T_SEMI];
        return n;
    };
    if[k == T_IDENT && (range_is[qword[t + 8], qword[t + 16], "defer"] == 1 || range_is[qword[t + 8], qword[t + 16], "errdefer"] == 1)] {
        eval advance[];
        expr[n] = node_at[N_DEFER, t];
        if[qword[t + 16] == 8] {
            op set[qword[n + NFLAGS]] = F_ERR;
        };
        op set[qword[n + NA]] = parse_stmt[];
        return n;
    };
    if[k == KW_FUNC || k == KW_STORE || k == KW_USE || k == KW_TYPE || k == KW_ERRSET || k == KW_FOREIGN || k == KW_PUBLIC || k == KW_PRIVATE || k == KW_EXPORT || k == KW_PURE || k == KW_ISOLATED || k == KW_CONSTRAINT || k == KW_INTERFACE || k == KW_TIMELINE || k == KW_MODE || k == T_HASH] {
        // a nested declaration (fragments, local helpers)
        return parse_item[];
    };
    // expression statement; without ';' before '}' it is the implicit return
    expr[n] = node_at[N_EXPRSTMT, t];
    op set[qword[n + NA]] = parse_expr[0];
    if[accept[T_SEMI] == 0] {
        expr[ek] = qword[qword[n + NA]];
        if[cur_kind[] == T_RBRACE || cur_kind[] == T_EOF] {
            op set[qword[n + NFLAGS]] = F_NOSEMI;
        } elif[ek == N_MATCH || ek == N_IF || ek == N_BLOCK || ek == N_COMPTIME || ek == N_RAWBLOCK || ek == N_BLOCKEXPR] {
            // block-like expressions need no ';'
        } elif[G_frag == 1 && on_new_line[] == 1] {
            // book listings: one expression per line, no ';'
        } else {
            eval expect[T_SEMI, "';'"];
            eval sync_stmt[];
        };
    };
    return n;
}

// if[c] { } elif[c] { } else { }
declare func[parse_if()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_IF, t];
    if[cur_kind[] == T_LBRACK] {
        eval advance[];
        op set[qword[n + NA]] = parse_expr[0];
        eval expect[T_RBRACK, "']' after the condition"];
    } else {
        // if cond { ... }: accepted, the bracketed form is canonical
        op set[qword[n + NA]] = parse_expr_nobrace[];
    };
    op set[qword[n + NB]] = parse_block[];
    if[cur_kind[] == KW_ELIF] {
        op set[qword[n + NC]] = parse_if[];
    } elif[cur_kind[] == KW_ELSE] {
        eval advance[];
        if[cur_kind[] == KW_IF] {
            op set[qword[n + NC]] = parse_if[];
        } else {
            op set[qword[n + NC]] = parse_block[];
        };
    };
    return n;
}

// a limit slot: empty, `name = v`, `name op= v`, or an expression
declare func[parse_slot()] return[ptr] {
    if[cur_kind[] == T_RBRACK] {
        return 0;
    };
    expr[t] = cur_tok[];
    if[cur_kind[] == KW_MUT || cur_kind[] == KW_EXPR] {
        // limit[mut expr i = 0][...]: an explicit binding
        mut expr[f] = 0;
        if[accept[KW_MUT] == 1] {
            op set[f] = F_MUT;
        };
        eval accept[KW_EXPR];
        expr[nm] = expect_ident["a loop variable"];
        expr[n] = node_at[N_BIND, t];
        op set[qword[n + NFLAGS]] = f;
        if[nm != 0] {
            op set[qword[n + NA]] = qword[nm + 8];
            op set[qword[n + NB]] = qword[nm + 16];
        };
        if[accept[T_COLON] == 1] {
            op set[qword[n + NC]] = parse_type[1];
        };
        if[accept[T_EQ] == 1] {
            op set[qword[n + ND]] = parse_expr[0];
        };
        return n;
    };
    expr[lhs] = parse_expr[0];
    expr[ok] = cur_kind[];
    if[ok == T_EQ || (ok > T_ASSIGN_OFS && ok < T_ASSIGN_OFS + 80)] {
        eval advance[];
        expr[n] = node_at[N_ASSIGN, t];
        op set[qword[n + NA]] = lhs;
        op set[qword[n + NC]] = ok;
        op set[qword[n + NB]] = parse_expr[0];
        return n;
    };
    return lhs;
}

// limit { }, limit[cond] { }, limit[cond][step] { }, limit[init][cond][step] { }:
// the bracket count picks the form (book 10.9)
declare func[parse_limit()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_LIMIT, t];
    mut expr[g] = 0;
    mut expr[s0] = 0;
    mut expr[s1] = 0;
    mut expr[s2] = 0;
    limit[][g < 3 && cur_kind[] == T_LBRACK][] {
        eval advance[];
        expr[v] = parse_slot[];
        eval expect[T_RBRACK, "']'"];
        if[g == 0] {
            op set[s0] = v;
        } elif[g == 1] {
            op set[s1] = v;
        } else {
            op set[s2] = v;
        };
        op set[g] += 1;
    };
    if[g == 3] {
        op set[qword[n + NA]] = s0;
        op set[qword[n + NB]] = s1;
        op set[qword[n + NC]] = s2;
    } else {
        op set[qword[n + NB]] = s0;
        op set[qword[n + NC]] = s1;
    };
    eval parse_loop_invariants[n];
    op set[qword[n + ND]] = parse_block[];
    eval accept[T_SEMI];
    return n;
}

// over[i = a to b step k reverse] { body }
declare func[parse_over()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_OVER, t];
    eval expect[T_LBRACK, "'['"];
    expr[nm] = expect_ident["the loop variable"];
    if[nm != 0] {
        op set[qword[n + NA]] = qword[nm + 8];
        op set[qword[n + NB]] = qword[nm + 16];
    };
    eval expect[T_EQ, "'='"];
    op set[qword[n + NC]] = parse_expr[0];
    if[at_word["until"] == 1] {
        // over[i = a until b]: half-open, zero iterations when a = b
        eval advance[];
        op set[qword[n + NFLAGS]] = F_UNTIL;
    } else {
        eval expect[KW_TO, "'to' or 'until'"];
    };
    op set[qword[n + ND]] = parse_expr[0];
    if[accept[KW_STEP] == 1] {
        op set[qword[n + NE]] = parse_expr[0];
    };
    if[accept[KW_REVERSE] == 1] {
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_REVERSE;
    };
    eval expect[T_RBRACK, "']'"];
    eval parse_loop_invariants[n];
    op set[qword[n + NF]] = parse_block[];
    eval accept[T_SEMI];
    return n;
}

// match x { pattern [where guard] => body, ... }
declare func[parse_match()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_MATCH, t];
    if[cur_kind[] == T_LBRACK] {
        // match[x] (the seed's spelling) is accepted too
        eval advance[];
        op set[qword[n + NA]] = parse_expr[0];
        eval expect[T_RBRACK, "']'"];
    } else {
        op set[qword[n + NA]] = parse_expr_nobrace[];
    };
    if[expect[T_LBRACE, "'{' and the match arms"] == 0] {
        eval sync_stmt[];
        return n;
    };
    expr[head] = fe_alloc[8];
    limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        expr[at] = cur_tok[];
        expr[arm] = node_at[N_ARM, at];
        op set[qword[arm + NA]] = parse_pattern[];
        if[at_word["where"] == 1] {
            eval advance[];
            op set[qword[arm + NB]] = parse_expr[0];
        };
        if[expect[T_FATARROW, "'=>'"] == 1] {
            if[cur_kind[] == T_LBRACE] {
                op set[qword[arm + NC]] = parse_block[];
            } else {
                op set[qword[arm + NC]] = parse_arm_body[];
            };
        } else {
            eval sync_stmt[];
        };
        eval list_append[head, arm];
        eval accept[T_COMMA];
        eval accept[T_SEMI];
        if[G_pos == before] {
            eval advance[];
        };
    };
    eval expect[T_RBRACE, "'}' to close the match"];
    op set[qword[n + NB]] = qword[head];
    return n;
}

// an arm body: an expression, `return value`, `break`, or `halt`
declare func[parse_arm_body()] return[ptr] {
    expr[t] = cur_tok[];
    if[cur_kind[] == KW_SET] {
        eval advance[];
        expr[n] = node_at[N_SET, t];
        op set[qword[n + NA]] = parse_expr[0];
        expr[ok] = cur_kind[];
        if[ok == T_EQ || (ok > T_ASSIGN_OFS && ok < T_ASSIGN_OFS + 80)] {
            eval advance[];
            op set[qword[n + NC]] = ok;
            op set[qword[n + NB]] = parse_expr[0];
        } else {
            eval parse_error["expected '=' or a compound assignment"];
        };
        return n;
    };
    if[cur_kind[] == KW_OP || (cur_kind[] == KW_EVAL && peek_kind[1] != T_LBRACK)] {
        eval advance[];
        mut expr[n] = 0;
        if[qword[t] == KW_OP] {
            op set[n] = node_at[N_OPSTMT, t];
        } else {
            op set[n] = node_at[N_EVAL, t];
        };
        op set[qword[n + NA]] = parse_expr[0];
        return n;
    };
    if[cur_kind[] == KW_RETURN] {
        eval advance[];
        expr[n] = node_at[N_RETURN, t];
        if[cur_kind[] != T_COMMA && cur_kind[] != T_RBRACE && cur_kind[] != T_RBRACK] {
            op set[qword[n + NA]] = parse_expr[0];
        };
        return n;
    };
    if[cur_kind[] == KW_BREAK] {
        eval advance[];
        return node_at[N_BREAK, t];
    };
    if[cur_kind[] == KW_CONTINUE] {
        eval advance[];
        return node_at[N_CONTINUE, t];
    };
    if[cur_kind[] == KW_GUARD] {
        return parse_guard[];
    };
    if[cur_kind[] == KW_HALT] {
        eval advance[];
        return node_at[N_HALT, t];
    };
    return parse_expr[0];
}

// guard[condition] else { failure }: the failure block must leave this flow.
declare func[parse_guard()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_GUARD, t];
    eval expect[T_LBRACK, "'[' after guard"];
    op set[qword[n + NA]] = parse_expr[0];
    eval expect[T_RBRACK, "']' after the guard condition"];
    eval expect[KW_ELSE, "'else' after the guard condition"];
    op set[qword[n + NB]] = parse_block[];
    eval accept[T_SEMI];
    return n;
}

// patterns: literals, ranges a..b, _, Variant[bindings], bindings,
// tuples (a, b), arrays [a, ..rest], type names
declare func[parse_pattern()] return[ptr] {
    expr[t] = cur_tok[];
    if[qword[t] == T_IDENT && range_is[qword[t + 8], qword[t + 16], "_"] == 1] {
        eval advance[];
        return node_at[N_WILD, t];
    };
    if[cur_kind[] == T_DOTDOT] {
        // ..rest in an array pattern
        eval advance[];
        expr[r] = node_at[N_RANGE, t];
        if[cur_kind[] == T_IDENT] {
            op set[qword[r + NB]] = node_text[N_IDENT, advance[]];
        };
        return r;
    };
    expr[p] = parse_expr[T_DOTDOT];
    if[cur_kind[] == T_DOTDOT] {
        eval advance[];
        expr[r] = node_at[N_RANGE, t];
        op set[qword[r + NA]] = p;
        if[cur_kind[] != T_FATARROW && cur_kind[] != T_COMMA && cur_kind[] != T_RBRACK] {
            op set[qword[r + NB]] = parse_expr[T_DOTDOT];
        };
        return r;
    };
    if[cur_kind[] == T_PIPE] {
        // alternatives: A | B => ...
        expr[u] = node_at[N_TYPEUNION, t];
        expr[head] = fe_alloc[8];
        eval list_append[head, p];
        limit[][accept[T_PIPE] == 1][] {
            eval list_append[head, parse_expr[T_DOTDOT]];
        };
        op set[qword[u + NA]] = qword[head];
        return u;
    };
    return p;
}

// ── expressions ─────────────────────────────────────────────────────────

// binary operator precedence (book 6.2): larger binds tighter; 0 = not a
// binary operator
declare func[binop_prec(k[int])] return[int] {
    if[k == T_CARET] { return 11; };
    if[k == T_STAR || k == T_SLASH || k == T_PERCENT || k == T_STARSTAR || k == T_STARW || k == T_STARS] { return 10; };
    if[k == T_PLUS || k == T_MINUS || k == T_PLUSPLUS || k == T_PLUSW || k == T_MINUSW || k == T_PLUSS || k == T_MINUSS] { return 9; };
    if[k == T_SHL || k == T_SHR || k == T_ROTL || k == T_ROTR] { return 8; };
    if[k == T_LT || k == T_GT || k == T_LE || k == T_GE] { return 7; };
    if[k == T_EQEQ || k == T_NE] { return 6; };
    if[k == T_AMP] { return 5; };
    if[k == T_XOR] { return 4; };
    if[k == T_PIPE] { return 3; };
    if[k == T_ANDAND || k == KW_AND] { return 2; };
    if[k == T_OROR || k == KW_OR || k == KW_XOR || k == KW_NOR] { return 1; };
    return 0;
}

// G_nobrace: while parsing a match scrutinee, `{` ends the expression
expr[G_nobrace] = 0;

declare func[parse_expr_nobrace()] return[ptr] {
    expr[save] = G_nobrace;
    op set[G_nobrace] = 1;
    expr[e] = parse_expr[0];
    op set[G_nobrace] = save;
    return e;
}

// parse_expr(stop): Pratt loop over binary operators. A nonzero stop is a
// token kind that ends the expression (T_DOTDOT in patterns).
declare func[parse_expr(stop[int])] return[ptr] {
    return parse_binary[1, stop];
}

declare func[parse_binary(min[int], stop[int])] return[ptr] {
    mut expr[lhs] = parse_unary[];
    limit[][][] {
        expr[t] = cur_tok[];
        expr[k] = qword[t];
        if[k == stop && stop != 0] {
            return lhs;
        };
        if[k == T_DOTDOT && stop == 0 && min <= 1] {
            // a range a..b (slices, loops, patterns)
            eval advance[];
            expr[r] = node_at[N_RANGE, t];
            op set[qword[r + NA]] = lhs;
            if[starts_expr[cur_kind[]] == 1] {
                op set[qword[r + NB]] = parse_binary[2, stop];
            };
            op set[lhs] = r;
        } else {
            expr[p] = binop_prec[k];
            if[p == 0 || p < min] {
                return lhs;
            };
            eval advance[];
            // ^ is right-associative; everything else is left
            mut expr[next_min] = p + 1;
            if[k == T_CARET] {
                op set[next_min] = p;
            };
            expr[rhs] = parse_binary[next_min, stop];
            expr[b] = node_at[N_BINARY, t];
            mut expr[opk] = k;
            if[k == KW_AND] {
                op set[opk] = T_ANDAND;
            };
            if[k == KW_OR] {
                op set[opk] = T_OROR;
            };
            op set[qword[b + NA]] = opk;
            op set[qword[b + NB]] = lhs;
            op set[qword[b + NC]] = rhs;
            op set[lhs] = b;
        };
    };
    return lhs;
}

// can this token start an expression?
declare func[starts_expr(k[int])] return[int] {
    if[k == T_RBRACK || k == T_RPAREN || k == T_RBRACE || k == T_COMMA || k == T_SEMI || k == T_FATARROW || k == T_EOF || k == T_EQ] {
        return 0;
    };
    if[k == KW_TO || k == KW_STEP || k == KW_REVERSE] {
        return 0;
    };
    return 1;
}

declare func[parse_unary()] return[ptr] {
    expr[t] = cur_tok[];
    expr[k] = qword[t];
    if[k == T_MINUS || k == T_BANG || k == T_TILDE || k == T_MINUSW || k == KW_NOT] {
        eval advance[];
        expr[n] = node_at[N_UNARY, t];
        mut expr[opk] = k;
        if[k == KW_NOT] {
            op set[opk] = T_BANG;
        };
        op set[qword[n + NA]] = opk;
        op set[qword[n + NB]] = parse_unary[];
        return n;
    };
    if[k == KW_OWN || (k == KW_MUT && peek_kind[1] != KW_EXPR)] {
        // own T / mut slice[T] in type positions inside expressions
        eval advance[];
        expr[n] = node_at[N_UNARY, t];
        op set[qword[n + NA]] = k;
        op set[qword[n + NB]] = parse_unary[];
        return n;
    };
    return parse_postfix[parse_primary[]];
}

// [args]: expressions or name = value
declare func[parse_args(close[int])] return[ptr] {
    expr[head] = fe_alloc[8];
    mut expr[tail] = 0;
    limit[][cur_kind[] != close && cur_kind[] != T_EOF][] {
        expr[t] = cur_tok[];
        mut expr[a] = 0;
        expr[k1] = peek_kind[1];
        if[qword[t] == T_IDENT && (k1 == T_EQ || (k1 > T_ASSIGN_OFS && k1 < T_ASSIGN_OFS + 80))] {
            eval advance[];
            op set[a] = node_text[N_NAMEDARG, t];
            op set[qword[a + ND]] = advance[];
            op set[qword[a + ND]] = qword[qword[a + ND]];
            op set[qword[a + NC]] = parse_expr[0];
        } elif[qword[t] == T_IDENT && k1 == T_COLON && close == T_RBRACK] {
            // a binding in a bracket list (closure params): name: T
            eval advance[];
            eval advance[];
            op set[a] = node_text[N_PARAM, t];
            op set[qword[a + NC]] = parse_type[0];
        } elif[qword[t] == T_COLON && k1 == close] {
            // [:] the whole container as a slice (book 6.7)
            eval advance[];
            op set[a] = node_at[N_RANGE, t];
        } elif[qword[t] == T_DOTDOT && close == T_RBRACK] {
            // [..b] / [..]: an open-start slice (book 6.10)
            eval advance[];
            op set[a] = node_at[N_RANGE, t];
            if[cur_kind[] != close] {
                op set[qword[a + NB]] = parse_expr[0];
            };
        } elif[cur_kind[] == T_IDENT && range_is[qword[t + 8], qword[t + 16], "_"] == 1 && (k1 == T_FATARROW)] {
            eval advance[];
            op set[a] = node_at[N_WILD, t];
        } else {
            op set[a] = parse_type_or_expr[];
            if[close == T_RBRACK && at_word["until"] == 1] {
                // x[a until b]: a half-open slice, empty when a = b (book 6.10)
                expr[ut] = advance[];
                expr[un] = node_at[N_RANGE, ut];
                op set[qword[un + NA]] = a;
                op set[qword[un + NB]] = parse_expr[0];
                op set[qword[un + NFLAGS]] = F_UNTIL;
                op set[a] = un;
            };
            if[cur_kind[] == KW_WRT] {
                // grad[f wrt x] (book 21.4)
                expr[wt] = advance[];
                expr[wn] = node_at[N_WRT, wt];
                op set[qword[wn + NA]] = a;
                op set[qword[wn + NB]] = parse_expr[0];
                op set[a] = wn;
            };
        };
        if[cur_kind[] == T_FATARROW] {
            // catch[Pattern => handler] arms inside brackets
            eval advance[];
            expr[arm] = node_at[N_ARM, t];
            op set[qword[arm + NA]] = a;
            op set[qword[arm + NC]] = parse_arm_body[];
            op set[a] = arm;
        };
        op set[tail] = list_push[head, tail, a];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    if[cur_kind[] != close] {
        if[close == T_RBRACK] {
            eval expect[close, "']' to close the bracket list"];
        } else {
            eval expect[close, "')'"];
        };
        eval sync_to_bracket[];
    } else {
        eval advance[];
    };
    return qword[head];
}

declare func[parse_postfix(e0[ptr])] return[ptr] {
    mut expr[e] = e0;
    limit[][e != 0][] {
        expr[t] = cur_tok[];
        expr[k] = qword[t];
        if[k == T_LBRACK] {
            eval advance[];
            expr[n] = node_at[N_APPLY, t];
            op set[qword[n + NA]] = e;
            op set[qword[n + NB]] = parse_args[T_RBRACK];
            op set[e] = n;
        } elif[k == T_LPAREN && qword[e] == N_IDENT] {
            eval advance[];
            expr[n] = node_at[N_APPLY, t];
            op set[qword[n + NA]] = e;
            op set[qword[n + NB]] = parse_args[T_RPAREN];
            op set[qword[n + NFLAGS]] = F_PAREN;
            op set[e] = n;
        } elif[k == T_DOT || k == T_DCOLON] {
            eval advance[];
            expr[m] = cur_tok[];
            if[qword[m] == T_IDENT || qword[m] == T_INT || (qword[m] >= KW_BASE && qword[m] <= KW_LAST)] {
                eval advance[];
                expr[n] = node_at[N_MEMBER, m];
                op set[qword[n + NA]] = e;
                op set[qword[n + NB]] = qword[m + 8];
                op set[qword[n + NC]] = qword[m + 16];
                if[k == T_DCOLON] {
                    op set[qword[n + NFLAGS]] = F_PATH;
                };
                op set[e] = n;
            } elif[k == T_DCOLON] {
                eval parse_error["expected a module member name after '::'"];
                return e;
            } else {
                eval parse_error["expected a member name after '.'"];
                return e;
            };
        } elif[k == T_QUESTION] {
            eval advance[];
            expr[n] = node_at[N_TRY, t];
            op set[qword[n + NA]] = e;
            op set[e] = n;
        } elif[k == KW_AS] {
            eval advance[];
            expr[n] = node_at[N_AS, t];
            op set[qword[n + NA]] = e;
            if[cur_kind[] == T_QUESTION] {
                // as? T: the checked optional form
                eval advance[];
                op set[qword[n + NFLAGS]] = F_RAW;
            };
            if[cur_kind[] == T_LBRACK] {
                // as[T] / as[truncate, T]
                eval advance[];
                op set[qword[n + NB]] = node_at[N_TUPLE, t];
                op set[qword[qword[n + NB] + NA]] = parse_args[T_RBRACK];
            } else {
                op set[qword[n + NB]] = parse_type[0];
            };
            op set[e] = n;
        } elif[k == T_IDENT && range_is[qword[t + 8], qword[t + 16], "catch"] == 1 && peek_kind[1] == T_LBRACK] {
            eval advance[];
            eval advance[];
            expr[n] = node_at[N_CATCH, t];
            op set[qword[n + NA]] = e;
            op set[qword[n + NB]] = parse_args[T_RBRACK];
            if[cur_kind[] == T_LBRACE] {
                op set[qword[n + NC]] = parse_block[];
            };
            op set[e] = n;
        } elif[k == T_LBRACE && qword[e] == N_IDENT && G_nobrace == 0 && is_type_like[e] == 1] {
            // not an initializer form in this language; stop here
            return e;
        } else {
            return e;
        };
    };
    return e;
}

// an identifier that can name a type (capitalized or a known type word)
declare func[is_type_like(e[ptr])] return[int] {
    return 0;
}

declare func[parse_primary()] return[ptr] {
    expr[t] = cur_tok[];
    expr[k] = qword[t];
    if[k == T_INT] {
        eval advance[];
        return node_text[N_INT, t];
    };
    if[k == T_FLOAT] {
        eval advance[];
        return node_text[N_FLOAT, t];
    };
    if[k == T_STR || k == T_RSTR] {
        eval advance[];
        expr[n] = node_text[N_STR, t];
        if[k == T_RSTR] {
            op set[qword[n + NFLAGS]] = F_RAW;
        };
        // adjacent literals concatenate? (no: ++ does) — one token
        return n;
    };
    if[k == T_CHAR] {
        eval advance[];
        return node_text[N_CHAR, t];
    };
    if[k == T_BYTE] {
        eval advance[];
        return node_text[N_BYTE, t];
    };
    if[k == KW_TRUE || k == KW_FALSE] {
        eval advance[];
        expr[n] = node_at[N_BOOL, t];
        if[k == KW_TRUE] {
            op set[qword[n + NA]] = 1;
        };
        return n;
    };
    if[k == KW_NULL] {
        eval advance[];
        return node_at[N_NULL, t];
    };
    if[k == KW_INFTY] {
        eval advance[];
        return node_at[N_INFTY, t];
    };
    if[k == T_IDENT && range_is[qword[t + 8], qword[t + 16], "typeof"] == 1 && peek_kind[1] != T_LBRACK && peek_kind[1] != T_LPAREN && starts_expr[peek_kind[1]] == 1 && on_new_line_at[G_pos + 1] == 0] {
        // typeof T (prose notation of book 1.x) = typeof[T]
        eval advance[];
        expr[tn] = node_at[N_APPLY, t];
        op set[qword[tn + NA]] = node_text[N_IDENT, t];
        op set[qword[tn + NB]] = parse_unary[];
        return tn;
    };
    if[k == KW_TAKE || k == KW_SWAP] {
        // take[p] / swap[p, v] (book 5.10): builtin operations
        eval advance[];
        expr[kn] = node_text[N_IDENT, t];
        op set[qword[kn + NC]] = k;
        return kn;
    };
    if[k == T_IDENT] {
        eval advance[];
        if[range_is[qword[t + 8], qword[t + 16], "_"] == 1] {
            return node_at[N_WILD, t];
        };
        return node_text[N_IDENT, t];
    };
    if[k == KW_ADDR || k == KW_DEREF] {
        eval advance[];
        if[expect[T_LBRACK, "'['"] == 0] {
            return node_at[N_NULL, t];
        };
        mut expr[n] = 0;
        if[k == KW_ADDR] {
            op set[n] = node_at[N_ADDR, t];
        } else {
            op set[n] = node_at[N_DEREF, t];
        };
        op set[qword[n + NA]] = parse_expr[0];
        // deref[p, T] / addr[x] also accept the formatter's trailing comma.
        if[accept[T_COMMA] == 1 && cur_kind[] != T_RBRACK] {
            op set[qword[n + NB]] = parse_type[0];
            eval accept[T_COMMA];
        };
        eval expect[T_RBRACK, "']'"];
        return n;
    };
    if[k == KW_EVAL && peek_kind[1] == KW_NUM] {
        // eval num g[x = 2, ...] (book 21.4): a formula evaluated
        eval advance[];
        eval advance[];
        expr[sn] = node_at[N_SYMEVAL, t];
        op set[qword[sn + NA]] = parse_unary[];
        return sn;
    };
    if[k == KW_EVAL && peek_kind[1] == T_LBRACK] {
        eval advance[];
        eval advance[];
        expr[n] = node_at[N_EVALEXPR, t];
        op set[qword[n + NA]] = parse_expr[0];
        eval expect[T_RBRACK, "']'"];
        return n;
    };
    if[k == KW_MATCH] {
        return parse_match[];
    };
    if[k == KW_COMPTIME && peek_kind[1] == T_LBRACE] {
        eval advance[];
        expr[n] = node_at[N_COMPTIME, t];
        op set[qword[n + NA]] = parse_block[];
        return n;
    };

    if[k == KW_IF] {
        return parse_if[];
    };
    if[k == T_LBRACE && G_nobrace == 0] {
        // a block used as a value: { stmts; value }
        expr[n] = node_at[N_BLOCKEXPR, t];
        op set[qword[n + NA]] = parse_block[];
        return n;
    };
    if[k == KW_FUNC] {
        return parse_func_type[];
    };
    if[k == KW_CLOSURE] {
        return parse_closure[];
    };
    if[k == T_LPAREN] {
        eval advance[];
        expr[first] = parse_type_or_expr[];
        if[cur_kind[] == T_COMMA] {
            expr[n] = node_at[N_TUPLE, t];
            expr[head] = fe_alloc[8];
            eval list_append[head, first];
            limit[][accept[T_COMMA] == 1][] {
                if[cur_kind[] == T_RPAREN] {
                    break;
                };
                eval list_append[head, parse_type_or_expr[]];
            };
            eval expect[T_RPAREN, "')'"];
            op set[qword[n + NA]] = qword[head];
            return n;
        };
        eval expect[T_RPAREN, "')'"];
        return first;
    };
    if[k == T_LBRACK] {
        // array literal [a, b, c]
        eval advance[];
        expr[n] = node_at[N_ARRAYLIT, t];
        op set[qword[n + NA]] = parse_args[T_RBRACK];
        return n;
    };
    if[k == T_ATNAME] {
        eval advance[];
        if[cur_kind[] == T_IDENT && peek_kind[1] == T_RAWBLOCK] {
            // @sigil x86_64 { ... }: the architecture-specific form (book 25.3)
            expr[arch] = advance[];
            expr[raw2] = advance[];
            expr[n2] = node_at[N_RAWBLOCK, t];
            op set[qword[n2 + NA]] = node_text[N_ATNAME, t];
            op set[qword[n2 + NB]] = qword[raw2 + 8];
            op set[qword[n2 + NC]] = qword[raw2 + 16];
            op set[qword[n2 + ND]] = node_text[N_IDENT, arch];
            return n2;
        };
        if[cur_kind[] == T_RAWBLOCK] {
            expr[raw] = advance[];
            expr[n] = node_at[N_RAWBLOCK, t];
            op set[qword[n + NA]] = node_text[N_ATNAME, t];
            op set[qword[n + NB]] = qword[raw + 8];
            op set[qword[n + NC]] = qword[raw + 16];
            return n;
        };
        if[cur_kind[] == T_LBRACE && is_decl_kw[peek_kind[1]] == 1] {
            // @ast { declarations } (book 22.4, 22.8): the tokens are kept
            // and parsed where the declarations are spliced, with the
            // generator's arguments substituted
            expr[dn] = node_at[N_BLOCKEXPR, t];
            op set[qword[dn + NFLAGS]] = F_RAW;
            op set[qword[dn + NTOKS]] = G_toks;
            op set[qword[dn + NTOKI]] = G_pos + 1;
            eval skip_balanced[];
            op set[qword[dn + NTOKN]] = G_pos - 1;
            return dn;
        };
        if[cur_kind[] == T_LBRACE] {
            // @ast { items }: quoted code
            expr[n] = node_at[N_BLOCKEXPR, t];
            op set[qword[n + NA]] = parse_block[];
            return n;
        };
        return node_text[N_ATNAME, t];
    };
    if[k == T_STAR] {
        // *T pointer sugar in a type argument
        eval advance[];
        expr[n] = node_at[N_UNARY, t];
        op set[qword[n + NA]] = T_STAR;
        op set[qword[n + NB]] = parse_unary[];
        return n;
    };
    if[k >= KW_BASE && k <= KW_LAST && is_type_keyword[k] == 1] {
        // int, str, ptr, array, ... in an expression: a type name
        eval advance[];
        expr[n] = node_text[N_IDENT, t];
        op set[qword[n + NC]] = k;
        return n;
    };
    if[k == T_HASH && peek_kind[1] == T_LBRACK] {
        // #[pure] as a value: an attribute for generated code (book 22.7)
        expr[an] = node_at[N_ATTR, t];
        eval advance[];
        if[peek_kind[1] != T_RBRACK && peek_kind[1] != T_EOF] {
            // the attribute's word (pure, readonly, ... are keywords)
            expr[aw] = G_toks + (G_pos + 1) * TOK_SIZE;
            op set[qword[an + NA]] = qword[aw + 8];
            op set[qword[an + NB]] = qword[aw + 16];
        };
        eval skip_balanced[];
        return an;
    };
    if[k == T_DOTDOT] {
        // ..hi (open range)
        eval advance[];
        expr[n] = node_at[N_RANGE, t];
        if[starts_expr[cur_kind[]] == 1] {
            op set[qword[n + NB]] = parse_binary[2, 0];
        };
        return n;
    };
    if[k >= KW_BASE && k <= KW_LAST && G_pos != G_last_err] {
        // a reserved word where a name was meant (sym, base, from, to)
        op set[G_last_err] = G_pos;
        expr[b] = buf_new[96];
        eval buf_cstr[b, "Reserved keyword '"];
        eval buf_mem[b, qword[t + 8], qword[t + 16]];
        eval buf_cstr[b, "' cannot name a value here (book Appendix B lists the reserved words)"];
        eval diag_report[PH_PARSE, "P036", buf_cstr_copy[b], G_psrc, qword[t + 24]];
    };
    eval parse_error["expected an expression"];
    return node_at[N_WILD, t];
}

declare func[is_type_keyword(k[int])] return[int] {
    if[k >= KW_INT && k <= KW_RAW] {
        return 1;
    };
    if[k == KW_STORE || k == KW_OP] {
        return 1;
    };
    return 0;
}

// func[P...] return[R] as a type
declare func[parse_func_type()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_TYPEFUNC, t];
    if[cur_kind[] == T_LBRACK] {
        eval advance[];
        expr[head] = fe_alloc[8];
        limit[][cur_kind[] != T_RBRACK && cur_kind[] != T_EOF][] {
            eval list_append[head, parse_type[0]];
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        eval expect[T_RBRACK, "']'"];
        op set[qword[n + NA]] = qword[head];
    };
    if[cur_kind[] == KW_RETURN && peek_kind[1] == T_LBRACK] {
        eval advance[];
        eval advance[];
        op set[qword[n + NB]] = parse_type[1];
        eval expect[T_RBRACK, "']'"];
    };
    return n;
}

// closure[captures][params] return[R] { body }
declare func[parse_closure()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_at[N_CLOSURE, t];
    if[cur_kind[] == T_LBRACK] {
        eval advance[];
        op set[qword[n + NA]] = parse_args[T_RBRACK];
    };
    if[cur_kind[] == T_LBRACK] {
        op set[qword[n + NB]] = parse_params[];
    };
    if[cur_kind[] == KW_RETURN && peek_kind[1] == T_LBRACK] {
        eval advance[];
        eval advance[];
        op set[qword[n + NC]] = parse_type[1];
        eval expect[T_RBRACK, "']'"];
    };
    if[cur_kind[] == T_LBRACE] {
        op set[qword[n + ND]] = parse_block[];
    };
    return n;
}

// ── types ───────────────────────────────────────────────────────────────

// a bracket argument: a type when it looks like one, else an expression
declare func[parse_type_or_expr()] return[ptr] {
    expr[k] = cur_kind[];
    if[k == T_STAR || k == KW_OWN || k == KW_FUNC || k == KW_ISOLATED] {
        return parse_type[1];
    };
    expr[e] = parse_expr[0];
    if[cur_kind[] == T_BANG] {
        // T!E inside a bracket list
        expr[t] = advance[];
        expr[b] = node_at[N_BINARY, t];
        op set[qword[b + NA]] = T_BANG;
        op set[qword[b + NB]] = e;
        op set[qword[b + NC]] = parse_type_atom[];
        return b;
    };
    return e;
}

// parse_type(unions): a type; with unions = 1, `A | B` forms a union
declare func[parse_type(unions[int])] return[ptr] {
    expr[t0] = cur_tok[];
    mut expr[ty] = parse_type_atom[];
    if[cur_kind[] == T_BANG] {
        expr[t] = advance[];
        expr[b] = node_at[N_BINARY, t];
        op set[qword[b + NA]] = T_BANG;
        op set[qword[b + NB]] = ty;
        op set[qword[b + NC]] = parse_type_atom[];
        op set[ty] = b;
    };
    if[unions == 1 && cur_kind[] == T_PIPE] {
        expr[u] = node_at[N_TYPEUNION, t0];
        expr[head] = fe_alloc[8];
        eval list_append[head, ty];
        limit[][accept[T_PIPE] == 1][] {
            mut expr[m] = parse_type_atom[];
            if[cur_kind[] == T_BANG] {
                expr[t] = advance[];
                expr[b] = node_at[N_BINARY, t];
                op set[qword[b + NA]] = T_BANG;
                op set[qword[b + NB]] = m;
                op set[qword[b + NC]] = parse_type_atom[];
                op set[m] = b;
            };
            eval list_append[head, m];
        };
        op set[qword[u + NA]] = qword[head];
        return u;
    };
    if[cur_kind[] == T_QUESTION] {
        // T? : optional sugar
        expr[t] = advance[];
        expr[q] = node_at[N_TRY, t];
        op set[qword[q + NA]] = ty;
        op set[qword[q + NFLAGS]] = F_RAW;
        op set[ty] = q;
    };
    return ty;
}

declare func[parse_type_atom()] return[ptr] {
    expr[t] = cur_tok[];
    expr[k] = qword[t];
    if[k == T_IDENT && is_builtin_refinement[qword[t + 8], qword[t + 16]] == 1 && (peek_kind[1] == T_IDENT || (peek_kind[1] >= KW_INT && peek_kind[1] <= KW_RAW))] {
        // prime i32 = prime[i32]: the adjective form (book 2.3.3)
        eval advance[];
        expr[ra] = node_at[N_APPLY, t];
        op set[qword[ra + NA]] = node_text[N_IDENT, t];
        op set[qword[ra + NB]] = parse_type_atom[];
        return ra;
    };
    if[k == T_QUESTION] {
        // ?T = T | null (book 1.8, 12.1)
        eval advance[];
        expr[qu] = node_at[N_TYPEUNION, t];
        expr[qinner] = parse_type_atom[];
        expr[qnull] = node_at[N_IDENT, t];
        op set[qword[qnull + NA]] = "null";
        op set[qword[qnull + NB]] = 4;
        op set[qword[qinner + NNEXT]] = qnull;
        op set[qword[qu + NA]] = qinner;
        return qu;
    };
    if[k == T_STAR] {
        eval advance[];
        expr[n] = node_at[N_UNARY, t];
        op set[qword[n + NA]] = T_STAR;
        op set[qword[n + NB]] = parse_type_atom[];
        return n;
    };
    if[k == KW_OWN || k == KW_MUT || k == KW_NOESCAPE || k == KW_INOUT || k == KW_ISOLATED] {
        eval advance[];
        expr[n] = node_at[N_UNARY, t];
        op set[qword[n + NA]] = k;
        op set[qword[n + NB]] = parse_type_atom[];
        return n;
    };
    if[k == KW_FUNC] {
        return parse_func_type[];
    };
    if[k == KW_CLOSURE && peek_kind[1] == T_LBRACK] {
        // closure[P...] return[R] as a type (book 13.16.1)
        expr[ct] = parse_func_type[];
        op set[qword[ct + NFLAGS]] = F_RAW;
        return ct;
    };
    if[k == T_LPAREN] {
        eval advance[];
        expr[n] = node_at[N_TUPLE, t];
        expr[head] = fe_alloc[8];
        limit[][cur_kind[] != T_RPAREN && cur_kind[] != T_EOF][] {
            eval list_append[head, parse_type[1]];
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        eval expect[T_RPAREN, "')'"];
        op set[qword[n + NA]] = qword[head];
        return n;
    };
    if[k == T_IDENT || (k >= KW_BASE && k <= KW_LAST && is_type_keyword[k] == 1) || k == KW_NULL || k == KW_VOID || k == KW_EXPR || k == KW_TYPE] {
        eval advance[];
        mut expr[n] = node_text[N_IDENT, t];
        if[k != T_IDENT] {
            op set[qword[n + NC]] = k;
        };
        // qualified names: io::File, geo::shape.Kind, IOError.Timeout
        limit[][(cur_kind[] == T_DOT || cur_kind[] == T_DCOLON) && peek_kind[1] == T_IDENT][] {
            expr[sep] = advance[];
            expr[m] = advance[];
            expr[mm] = node_at[N_MEMBER, m];
            if[qword[sep] == T_DCOLON] {
                op set[qword[mm + NFLAGS]] = F_PATH;
            };
            op set[qword[mm + NA]] = n;
            op set[qword[mm + NB]] = qword[m + 8];
            op set[qword[mm + NC]] = qword[m + 16];
            op set[n] = mm;
        };
        // type arguments, possibly several groups: ptr[int][1]
        limit[][cur_kind[] == T_LBRACK][] {
            expr[lb] = advance[];
            expr[a] = node_at[N_APPLY, lb];
            op set[qword[a + NA]] = n;
            op set[qword[a + NB]] = parse_args[T_RBRACK];
            op set[n] = a;
        };
        return n;
    };
    if[k == T_INT || k == T_MINUS] {
        // a dimension in a type argument
        return parse_expr[0];
    };
    eval parse_error["expected a type"];
    return node_at[N_WILD, t];
}

// pre[...] / post[...] / inv[...] at the current token
declare func[is_contract_word()] return[int] {
    if[peek_kind[1] != T_LBRACK] {
        return 0;
    };
    if[at_word["pre"] == 1 || at_word["post"] == 1 || at_word["inv"] == 1 || at_word["invariant"] == 1] {
        return 1;
    };
    return 0;
}

// does the current token start on a later line than the previous one?
declare func[on_new_line()] return[int] {
    if[G_pos == 0] {
        return 1;
    };
    expr[prev] = tok_at[G_pos - 1];
    expr[cur] = cur_tok[];
    if[(qword[cur + 24] >> 24) > (qword[prev + 24] >> 24)] {
        return 1;
    };
    return 0;
}

// is token i on a later line than token i - 1?
declare func[on_new_line_at(i[int])] return[int] {
    if[i <= 0] {
        return 1;
    };
    if[(qword[tok_at[i] + 24] >> 24) > (qword[tok_at[i - 1] + 24] >> 24)] {
        return 1;
    };
    return 0;
}

// reparse_decl(decl) -> a fresh AST of the same func/op/store declaration
// (generic instantiation, book 16.2.3: each instance is its own clone)
declare func[reparse_decl(d[ptr])] return[ptr] {
    op set[G_toks] = qword[d + NTOKS];
    op set[G_ntoks] = qword[d + NTOKN];
    op set[G_pos] = qword[d + NTOKI];
    op set[G_psrc] = qword[d + NSRC];
    op set[G_frag] = 0;
    op set[G_last_err] = 0 - 1;
    mut expr[n] = 0;
    if[qword[d] == N_STORE] {
        op set[n] = parse_store[];
    } else {
        op set[n] = parse_func[qword[d]];
    };
    op set[qword[n + NFLAGS]] = qword[d + NFLAGS];
    return n;
}

// pre[cond] / post[cond] / inv[cond]: an N_ATTR whose (a, b) is the
// keyword and c the condition
declare func[parse_contract()] return[ptr] {
    expr[t] = advance[];
    expr[n] = node_text[N_ATTR, t];
    eval expect[T_LBRACK, "'['"];
    op set[qword[n + NC]] = parse_expr[0];
    eval expect[T_RBRACK, "']' after the contract"];
    eval accept[T_SEMI];
    return n;
}

// contracts written before a function attach to it (book 17.2): a copy
// of each pending clause joins the function's own list
declare func[attach_contracts(pending[ptr], item[ptr])] return[void] {
    if[item == 0] {
        return;
    };
    if[qword[item] == N_ATTR && qword[item + ND] != 0 && range_is[qword[item + NA], qword[item + NB], "derive"] == 1] {
        op set[G_pend_derive] = qword[item + ND];
        return;
    };
    if[qword[item] == N_STORE && G_pend_derive != 0] {
        // the store's generators run once it is collected (book 22.8)
        op set[qword[item + NCON]] = G_pend_derive;
        op set[G_pend_derive] = 0;
    };
    if[qword[item] == N_ATTR && qword[item + NC] == 0] {
        // #[foreign("C")] and #[unsafe_ffi] qualify the next function
        if[range_is[qword[item + NA], qword[item + NB], "foreign"] == 1] {
            op set[G_attr_flags] = G_attr_flags | F_FOREIGN;
        } elif[range_is[qword[item + NA], qword[item + NB], "unsafe_ffi"] == 1] {
            op set[G_attr_flags] = G_attr_flags | F_UNSAFE_FFI;
        } elif[range_is[qword[item + NA], qword[item + NB], "unchecked"] == 1] {
            op set[G_attr_flags] = G_attr_flags | F_UNCHECKED;
        } elif[range_is[qword[item + NA], qword[item + NB], "packed"] == 1] {
            // #[packed] on the next store (book 26.5); parse_store consumes
            // it before the store's members are parsed
            op set[G_attr_flags] = G_attr_flags | F_PACKED;
        };
        return;
    };
    if[(qword[item] == N_FUNC || qword[item] == N_OPDECL) && G_attr_flags != 0] {
        op set[qword[item + NFLAGS]] = qword[item + NFLAGS] | G_attr_flags;
        op set[G_attr_flags] = 0;
    } elif[qword[item] != N_FUNC && qword[item] != N_OPDECL && qword[item] != N_ATTR] {
        op set[G_attr_flags] = 0;
    };
    if[qword[item] == N_ATTR && qword[item + NC] != 0 && range_is[qword[item + NA], qword[item + NB], "inv"] == 1] {
        // a store invariant belongs to the store, not the next op
        return;
    };
    if[qword[item] == N_ATTR && qword[item + NC] != 0] {
        expr[c] = fe_alloc[NODE_SIZE];
        eval fe_copy[c, item, NODE_SIZE];
        op set[qword[c + NNEXT]] = 0;
        eval list_append[pending, c];
        return;
    };
    if[(qword[item] == N_FUNC || qword[item] == N_OPDECL) && qword[pending] != 0] {
        mut expr[x] = qword[pending];
        limit[][x != 0][] {
            expr[nx] = qword[x + NNEXT];
            op set[qword[x + NNEXT]] = 0;
            eval list_append[item + NCON, x];
            op set[x] = nx;
        };
        op set[qword[pending]] = 0;
        return;
    };
    op set[qword[pending]] = 0;
}

// inv[...] after a loop header (book 17.8): the loop's clause list
declare func[parse_loop_invariants(n[ptr])] return[void] {
    limit[][is_contract_word[] == 1][] {
        eval list_append[n + NCON, parse_contract[]];
    };
}

// store invariants (book 17.6): each op of the store gets every inv[...]
// as a postcondition, with the store's field names read through its self
declare func[store_invariants(st[ptr])] return[void] {
    eval add_inv_op[st];
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_ATTR && qword[m + NC] != 0 && range_is[qword[m + NA], qword[m + NB], "inv"] == 1] {
            mut expr[om] = qword[st + NC];
            limit[][om != 0][] {
                expr[sp] = qword[om + NC];
                if[qword[om] == N_OPDECL && sp != 0 && qword[om + NE] != 0] {
                    expr[c] = fe_alloc[NODE_SIZE];
                    eval fe_copy[c, m, NODE_SIZE];
                    op set[qword[c + NNEXT]] = 0;
                    op set[qword[c + NA]] = "post";
                    op set[qword[c + NB]] = 4;
                    op set[qword[c + NC]] = inv_rewrite[qword[m + NC], st, sp];
                    eval list_append[om + NCON, c];
                };
                op set[om] = qword[om + NNEXT];
            };
        };
        op set[m] = qword[m + NNEXT];
    };
}

// a copy of expression n in which a bare field name of store st reads
// self.field (self = the op's first parameter sp)
declare func[inv_rewrite(n[ptr], st[ptr], sp[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    expr[c] = fe_alloc[NODE_SIZE];
    eval fe_copy[c, n, NODE_SIZE];
    expr[k] = qword[n];
    if[k == N_IDENT && store_has_field[st, qword[n + NA], qword[n + NB]] == 1] {
        expr[obj] = fe_alloc[NODE_SIZE];
        eval fe_copy[obj, n, NODE_SIZE];
        op set[qword[obj + NA]] = qword[sp + NA];
        op set[qword[obj + NB]] = qword[sp + NB];
        op set[qword[c]] = N_MEMBER;
        op set[qword[c + NA]] = obj;
        op set[qword[c + NB]] = qword[n + NA];
        op set[qword[c + NC]] = qword[n + NB];
        return c;
    };
    if[k == N_BINARY] {
        op set[qword[c + NB]] = inv_rewrite[qword[n + NB], st, sp];
        op set[qword[c + NC]] = inv_rewrite[qword[n + NC], st, sp];
    } elif[k == N_UNARY] {
        op set[qword[c + NB]] = inv_rewrite[qword[n + NB], st, sp];
    } elif[k == N_MEMBER || k == N_AS || k == N_EVALEXPR] {
        op set[qword[c + NA]] = inv_rewrite[qword[n + NA], st, sp];
    } elif[k == N_APPLY] {
        op set[qword[c + NA]] = inv_rewrite[qword[n + NA], st, sp];
        expr[head] = fe_alloc[8];
        mut expr[a] = qword[n + NB];
        limit[][a != 0][] {
            expr[ac] = inv_rewrite[a, st, sp];
            op set[qword[ac + NNEXT]] = 0;
            eval list_append[head, ac];
            op set[a] = qword[a + NNEXT];
        };
        op set[qword[c + NB]] = qword[head];
    };
    return c;
}

declare func[store_has_field(st[ptr], p[ptr], n[int])] return[int] {
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD && mem_eq[qword[m + NA], qword[m + NB], p, n] == 1] {
            return 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0;
}

// a store with invariants gets a hidden op __inv[self: S] {}: the
// invariants become its postconditions, and construction calls it
// (book 17.6: "construction is checked too")
declare func[add_inv_op(st[ptr])] return[void] {
    if[qword[st + NF] != 0] {
        // generic stores: per instance, not yet
        return;
    };
    mut expr[has] = 0;
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_ATTR && qword[m + NC] != 0 && range_is[qword[m + NA], qword[m + NB], "inv"] == 1] {
            op set[has] = 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    if[has == 0] {
        return;
    };
    expr[tn] = fe_alloc[NODE_SIZE];
    eval fe_copy[tn, st, NODE_SIZE];
    op set[qword[tn]] = N_IDENT;
    op set[qword[tn + NC]] = 0;
    op set[qword[tn + ND]] = 0;
    op set[qword[tn + NE]] = 0;
    op set[qword[tn + NF]] = 0;
    op set[qword[tn + NNEXT]] = 0;
    op set[qword[tn + NCON]] = 0;
    op set[qword[tn + NFLAGS]] = 0;
    expr[pm] = fe_alloc[NODE_SIZE];
    eval fe_copy[pm, tn, NODE_SIZE];
    op set[qword[pm]] = N_PARAM;
    op set[qword[pm + NA]] = "self";
    op set[qword[pm + NB]] = 4;
    op set[qword[pm + NC]] = tn;
    expr[body] = fe_alloc[NODE_SIZE];
    eval fe_copy[body, tn, NODE_SIZE];
    op set[qword[body]] = N_BLOCK;
    op set[qword[body + NA]] = 0;
    op set[qword[body + NB]] = 0;
    expr[fnode] = fe_alloc[NODE_SIZE];
    eval fe_copy[fnode, tn, NODE_SIZE];
    op set[qword[fnode]] = N_OPDECL;
    op set[qword[fnode + NA]] = "__inv";
    op set[qword[fnode + NB]] = 5;
    op set[qword[fnode + NC]] = pm;
    op set[qword[fnode + NE]] = body;
    eval list_append[st + NC, fnode];
}

// is a type node a bare meta-type name usable as a parameter category?
declare func[meta_param_name(tn[ptr])] return[int] {
    if[tn == 0 || qword[tn] != N_IDENT] {
        return 0;
    };
    expr[p] = qword[tn + NA];
    expr[n] = qword[tn + NB];
    if[range_is[p, n, "num"] == 1 || range_is[p, n, "word"] == 1 || range_is[p, n, "logical"] == 1 || range_is[p, n, "container"] == 1 || range_is[p, n, "mathematical"] == 1 || range_is[p, n, "aggregate"] == 1 || range_is[p, n, "structype"] == 1 || range_is[p, n, "optype"] == 1] {
        return 1;
    };
    return 0;
}

// a parameter typed by a meta-type (book 1.2 rule 2: "accept any value
// belonging to one of num's subtypes") is a generic parameter bounded by
// that meta-type: func f[x: num] is func f[__m0: num][x: __m0]. The names
// repeat on every parse, so instances re-parsed from tokens line up.
declare func[implicit_generics(fn[ptr])] return[void] {
    mut expr[k] = 0;
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        expr[tn] = qword[p + NC];
        if[meta_param_name[tn] == 1] {
            expr[nb] = buf_new[16];
            eval buf_cstr[nb, "__m"];
            eval buf_int[nb, k];
            expr[gname] = buf_cstr_copy[nb];
            expr[g] = fe_alloc[NODE_SIZE];
            eval fe_copy[g, p, NODE_SIZE];
            op set[qword[g + NA]] = gname;
            op set[qword[g + NB]] = buf_len[nb];
            op set[qword[g + NC]] = tn;
            op set[qword[g + ND]] = 0;
            op set[qword[g + NNEXT]] = 0;
            op set[qword[g + NCON]] = 0;
            expr[ref] = fe_alloc[NODE_SIZE];
            eval fe_copy[ref, tn, NODE_SIZE];
            op set[qword[ref + NA]] = gname;
            op set[qword[ref + NB]] = buf_len[nb];
            op set[qword[ref + NC]] = 0;
            op set[qword[p + NC]] = ref;
            eval list_append[fn + NF, g];
            op set[k] += 1;
        };
        op set[p] = qword[p + NNEXT];
    };
}

// a token that starts a declaration inside @ast { ... }
declare func[is_decl_kw(k[int])] return[int] {
    if[k == KW_FUNC || k == KW_STORE || k == KW_CONST || k == KW_TYPE || k == KW_PURE || k == KW_PUBLIC || k == KW_PRIVATE || k == KW_EXPORT || k == KW_READONLY] {
        return 1;
    };
    return 0;
}

// the substitution for identifier text (p, n): its entry in sub (entries
// of [name, len, kind (1 identifier, 2 string), value, value len]), or 0
declare func[ast_sub_find(sub[ptr], nsub[int], p[ptr], n[int])] return[ptr] {
    mut expr[i] = 0;
    limit[][i < nsub][i += 1] {
        expr[e] = sub + i * 40;
        if[mem_eq[qword[e], qword[e + 8], p, n] == 1] {
            return e;
        };
    };
    return 0;
}

declare func[tok_copy(dst[ptr], src[ptr])] return[void] {
    eval fe_copy[dst, src, TOK_SIZE];
}

// a token with new text: an identifier, or a string literal of the value
declare func[tok_text(dst[ptr], like[ptr], kind[int], p[ptr], n[int])] return[void] {
    eval fe_copy[dst, like, TOK_SIZE];
    op set[qword[dst]] = kind;
    op set[qword[dst + 8]] = p;
    op set[qword[dst + 16]] = n;
}

// parse the declarations of an @ast { ... } block (book 22.4, 22.8) from
// a copy of its tokens in which the generator's parameters are replaced:
// a type parameter by its type's name, a string parameter by its value
// (as a string literal, or spliced into a name: get_(field), x.(field))
declare func[parse_ast_items(blk[ptr], sub[ptr], nsub[int])] return[ptr] {
    expr[toks] = qword[blk + NTOKS];
    expr[tok_start] = qword[blk + NTOKI];
    expr[tok_end] = qword[blk + NTOKN];
    expr[out] = fe_alloc[(tok_end - tok_start + 2) * TOK_SIZE];
    mut expr[o] = 0;
    mut expr[i] = tok_start;
    limit[][i < tok_end][] {
        expr[t] = toks + i * TOK_SIZE;
        expr[k] = qword[t];
        mut expr[done] = 0;
        if[i + 3 < tok_end && (k == T_IDENT || k == T_DOT) && qword[t + TOK_SIZE] == T_LPAREN && qword[t + 2 * TOK_SIZE] == T_IDENT && qword[t + 3 * TOK_SIZE] == T_RPAREN] {
            expr[pt] = t + 2 * TOK_SIZE;
            expr[e] = ast_sub_find[sub, nsub, qword[pt + 8], qword[pt + 16]];
            expr[lp] = t + TOK_SIZE;
            if[e != 0 && (k == T_DOT || qword[t + 8] + qword[t + 16] == qword[lp + 8])] {
                if[k == T_DOT] {
                    // x.(field): the member named by the value
                    eval tok_copy[out + o * TOK_SIZE, t];
                    op set[o] += 1;
                    eval tok_text[out + o * TOK_SIZE, pt, T_IDENT, qword[e + 24], qword[e + 32]];
                } else {
                    // get_(field): one identifier
                    expr[nb] = buf_new[64];
                    eval buf_mem[nb, qword[t + 8], qword[t + 16]];
                    eval buf_mem[nb, qword[e + 24], qword[e + 32]];
                    eval tok_text[out + o * TOK_SIZE, t, T_IDENT, buf_cstr_copy[nb], buf_len[nb]];
                };
                op set[o] += 1;
                op set[i] += 4;
                op set[done] = 1;
            };
        };
        if[done == 0 && k == T_IDENT] {
            expr[e2] = ast_sub_find[sub, nsub, qword[t + 8], qword[t + 16]];
            if[e2 != 0] {
                if[qword[e2 + 16] == 1] {
                    eval tok_text[out + o * TOK_SIZE, t, T_IDENT, qword[e2 + 24], qword[e2 + 32]];
                } else {
                    expr[sb] = buf_new[64];
                    eval buf_byte[sb, 34];
                    eval buf_mem[sb, qword[e2 + 24], qword[e2 + 32]];
                    eval buf_byte[sb, 34];
                    eval tok_text[out + o * TOK_SIZE, t, T_STR, buf_cstr_copy[sb], buf_len[sb]];
                };
                op set[o] += 1;
                op set[i] += 1;
                op set[done] = 1;
            };
        };
        if[done == 0] {
            eval tok_copy[out + o * TOK_SIZE, t];
            op set[o] += 1;
            op set[i] += 1;
        };
    };
    // the end of the copied range
    eval tok_copy[out + o * TOK_SIZE, toks + tok_end * TOK_SIZE];
    op set[qword[out + o * TOK_SIZE]] = T_EOF;
    // parse it as top-level declarations, then restore the parser
    expr[s_toks] = G_toks;
    expr[s_ntoks] = G_ntoks;
    expr[s_pos] = G_pos;
    expr[s_src] = G_psrc;
    expr[s_frag] = G_frag;
    op set[G_toks] = out;
    op set[G_ntoks] = o + 1;
    op set[G_pos] = 0;
    op set[G_psrc] = qword[blk + NSRC];
    op set[G_frag] = 0;
    expr[head] = fe_alloc[8];
    limit[][cur_kind[] != T_EOF][] {
        expr[before] = G_pos;
        expr[item] = parse_item[];
        if[item != 0] {
            eval list_append[head, item];
        };
        if[G_pos == before] {
            eval advance[];
        };
    };
    op set[G_toks] = s_toks;
    op set[G_ntoks] = s_ntoks;
    op set[G_pos] = s_pos;
    op set[G_psrc] = s_src;
    op set[G_frag] = s_frag;
    return qword[head];
}

declare func[is_builtin_refinement(p[ptr], n[int])] return[int] {
    if[range_is[p, n, "positive"] == 1 || range_is[p, n, "nonnegative"] == 1 || range_is[p, n, "even"] == 1 || range_is[p, n, "prime"] == 1 || range_is[p, n, "composite"] == 1] {
        return 1;
    };
    if[range_is[p, n, "empty"] == 1 || range_is[p, n, "nonempty"] == 1 || range_is[p, n, "ascii"] == 1 || range_is[p, n, "utf8_valid"] == 1 || range_is[p, n, "printable"] == 1] {
        return 1;
    };
    return 0;
}

// pred even[n: i64] = n % 2 == 0;  /  predicate Positive[x: i64] = x > 0;
// (book 13.7, 2.3.3): a pure function returning bool { return cond; }
declare func[parse_pred()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_FUNC, kt];
    op set[qword[n + NTOKS]] = G_toks;
    op set[qword[n + NTOKI]] = G_pos - 1;
    op set[qword[n + NTOKN]] = G_ntoks;
    expr[nm] = expect_ident["a predicate name"];
    if[nm == 0] {
        eval sync_stmt[];
        return n;
    };
    op set[qword[n + NA]] = qword[nm + 8];
    op set[qword[n + NB]] = qword[nm + 16];
    op set[qword[n + NPOS]] = qword[nm + 24];
    op set[qword[n + NC]] = parse_params[];
    expr[bt] = node_at[N_IDENT, kt];
    op set[qword[bt + NA]] = "bool";
    op set[qword[bt + NB]] = 4;
    op set[qword[n + ND]] = bt;
    eval expect[T_EQ, "'=' and the predicate's condition"];
    expr[ret] = node_at[N_RETURN, kt];
    op set[qword[ret + NA]] = parse_expr[0];
    eval accept[T_SEMI];
    expr[body] = node_at[N_BLOCK, kt];
    op set[qword[body + NA]] = ret;
    op set[qword[n + NE]] = body;
    op set[qword[n + NFLAGS]] = F_PURE | F_PRED;
    return n;
}

// defaults[immutable, effects]; (book 18.11)
declare func[parse_defaults()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_DEFAULTS, kt];
    eval expect[T_LBRACK, "'['"];
    limit[][cur_kind[] != T_RBRACK && cur_kind[] != T_EOF][] {
        expr[w] = cur_tok[];
        if[qword[w] == T_IDENT && range_is[qword[w + 8], qword[w + 16], "immutable"] == 1] {
            op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | 1;
        } elif[qword[w] == T_IDENT && range_is[qword[w + 8], qword[w + 16], "effects"] == 1] {
            op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | 2;
        } else {
            eval parse_error["defaults[...] takes immutable and effects (book 18.11)"];
        };
        eval advance[];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    eval expect[T_RBRACK, "']'"];
    eval accept[T_SEMI];
    return n;
}

// a function with no effect level of its own
declare func[undeclared_effect(fn[ptr])] return[int] {
    if[(qword[fn + NFLAGS] & (F_PURE | F_READONLY | F_ISOLATED | F_UNSAFE | F_EFFECT | F_FOREIGN | F_RAWBODY | F_COMPTIME | F_MACRO)) != 0] {
        return 0;
    };
    return 1;
}

// defaults[effects]: undeclared functions and ops are pure. (immutable is
// already how bindings behave: expr is fixed, mut expr opts in.)
declare func[apply_defaults(prog[ptr])] return[void] {
    mut expr[eff] = 0;
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_DEFAULTS && (qword[it + NFLAGS] & 2) != 0] {
            op set[eff] = 1;
        };
        op set[it] = qword[it + NNEXT];
    };
    if[eff == 0] {
        return;
    };
    op set[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_FUNC && undeclared_effect[it] == 1] {
            op set[qword[it + NFLAGS]] = qword[it + NFLAGS] | F_PURE;
        };
        if[qword[it] == N_STORE] {
            mut expr[m] = qword[it + NC];
            limit[][m != 0][] {
                if[(qword[m] == N_OPDECL || qword[m] == N_FUNC) && undeclared_effect[m] == 1] {
                    op set[qword[m + NFLAGS]] = qword[m + NFLAGS] | F_PURE;
                };
                op set[m] = qword[m + NNEXT];
            };
        };
        op set[it] = qword[it + NNEXT];
    };
}

// @before / @after followed by [
declare func[at_hook_name()] return[int] {
    expr[t] = cur_tok[];
    if[qword[t] == T_ATNAME && peek_kind[1] == T_LBRACK && (range_is[qword[t + 8], qword[t + 16], "@before"] == 1 || range_is[qword[t + 8], qword[t + 16], "@after"] == 1)] {
        return 1;
    };
    return 0;
}

// before[f] / after[f] (the current token is the word, with or without
// @): an N_ATTR naming the hook, c = the target (book 18.3)
declare func[parse_hook_clause()] return[ptr] {
    expr[hk] = advance[];
    expr[hn] = node_text[N_ATTR, hk];
    if[deref[qword[hk + 8]] == 64] {
        op set[qword[hn + NA]] = qword[hk + 8] + 1;
        op set[qword[hn + NB]] = qword[hk + 16] - 1;
    };
    eval expect[T_LBRACK, "'['"];
    expr[ht] = expect_ident["the function the hook runs around"];
    if[ht != 0] {
        op set[qword[hn + NC]] = node_text[N_IDENT, ht];
    };
    eval expect[T_RBRACK, "']'"];
    return hn;
}

// use header "math.h" (as m)? ({ sin, cos })?; (book 26.4.3): a use whose
// module the driver makes from the header; NF = the header name, the path
// is its stem (math), F_FOREIGN marks it
declare func[parse_use_header()] return[ptr] {
    expr[kt] = advance[];
    expr[n] = node_at[N_USE, kt];
    expr[hw] = cur_tok[];
    if[cur_kind[] == T_IDENT] {
        // use header "x.h" (the older spelling of use "x.h")
        if[range_is[qword[hw + 8], qword[hw + 16], "header"] == 0] {
            eval parse_error["expected 'use \"name.h\"'"];
        };
        eval advance[];
    };
    expr[st] = advance[];
    // the token keeps its quotes
    expr[hp] = qword[st + 8] + 1;
    expr[hn] = qword[st + 16] - 2;
    op set[qword[n + NF]] = fe_cstr_of[hp, hn];
    op set[qword[n + NFLAGS]] = F_FOREIGN;
    // the stem: after the last /, before the last ., lower case
    mut expr[b0] = 0;
    mut expr[e0] = hn;
    mut expr[i] = 0;
    limit[][i < hn][i += 1] {
        if[deref[hp + i] == 47] {
            op set[b0] = i + 1;
        };
    };
    op set[i] = hn - 1;
    limit[][i > b0][i -= 1] {
        if[deref[hp + i] == 46] {
            op set[e0] = i;
            break;
        };
    };
    expr[sb] = buf_new[32];
    op set[i] = b0;
    limit[][i < e0][i += 1] {
        mut expr[c] = deref[hp + i];
        if[c >= 65 && c <= 90] {
            op set[c] = c + 32;
        };
        if[is_ident_char[c] == 0] {
            op set[c] = 95;
        };
        eval buf_byte[sb, c];
    };
    expr[stem] = node_at[N_IDENT, st];
    op set[qword[stem + NA]] = buf_cstr_copy[sb];
    op set[qword[stem + NB]] = buf_len[sb];
    op set[qword[n + NA]] = stem;
    if[accept[KW_AS] == 1] {
        expr[al] = expect_ident["an alias"];
        if[al != 0] {
            op set[qword[n + NC]] = node_text[N_IDENT, al];
        };
    };
    if[accept[T_LBRACE] == 1] {
        expr[head] = fe_alloc[8];
        limit[][cur_kind[] != T_RBRACE && cur_kind[] != T_EOF][] {
            expr[it] = expect_ident["a declaration of the header"];
            if[it == 0] {
                break;
            };
            eval list_append[head, node_text[N_IDENT, it]];
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        eval expect[T_RBRACE, "'}'"];
        op set[qword[n + ND]] = qword[head];
    };
    eval accept[T_SEMI];
    return n;
}
