// compiler/production/semx.sig — semantic analysis, continued: declarations
// generated at compile time (book ch. 22) and the per-target declarations
// of book 25.3 / 31.4. Split from sema.sig, which is at the seed's limits.

declare op[semx_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

// ── meta-programming (book ch. 22) ──────────────────────────────────────

// replace n by a string literal holding bytes p[0..len)
declare func[make_str_lit(n[ptr], p[ptr], len[int])] return[void] {
    expr[b] = buf_new[len + 16];
    eval buf_byte[b, 34];
    mut expr[i] = 0;
    limit[][i < len][i += 1] {
        expr[c] = deref[p + i];
        if[c >= 32 && c <= 126 && c != 34 && c != 92] {
            eval buf_byte[b, c];
        } else {
            eval buf_cstr[b, "\\x"];
            eval buf_byte[b, hex_digit[c >> 4]];
            eval buf_byte[b, hex_digit[c & 15]];
        };
    };
    eval buf_byte[b, 34];
    expr[nxt] = qword[n + NNEXT];
    op set[qword[n]] = N_STR;
    op set[qword[n + NA]] = buf_cstr_copy[b];
    op set[qword[n + NB]] = buf_len[b];
    op set[qword[n + NC]] = 0;
    op set[qword[n + ND]] = 0;
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
    op set[qword[n + NTY]] = 0;
    op set[qword[n + NFLAGS]] = 0;
    op set[qword[n + NNEXT]] = nxt;
}

declare func[hex_digit(v[int])] return[int] {
    if[v < 10] {
        return 48 + v;
    };
    return 87 + v;
}

// @embedFile["path"] (book 22.3): the file's bytes as a str, the path
// taken relative to the project root (the SIGMA.toml directory, else the
// root module's directory); D039 when missing
declare func[check_embed(n[ptr], args[ptr], want[ptr])] return[ptr] {
    if[args == 0 || qword[args] != N_STR || qword[args + NB] < 2] {
        eval sem_err["S006", n, "@embedFile takes a string literal path"];
        return set_ty[n, ty_error[]];
    };
    expr[rel] = buf_new[128];
    eval buf_mem[rel, qword[args + NA] + 1, qword[args + NB] - 2];
    expr[full] = buf_new[256];
    expr[proot] = module_root_dir[diag_source_path[0]];
    if[deref[qword[args + NA] + 1] != 47 && proot != 0] {
        eval buf_cstr[full, proot];
    } elif[deref[qword[args + NA] + 1] != 47] {
        expr[root] = diag_source_path[0];
        mut expr[cut] = 0 - 1;
        mut expr[i] = 0;
        limit[][deref[root + i] != 0][i += 1] {
            if[deref[root + i] == 47] {
                op set[cut] = i;
            };
        };
        if[cut >= 0] {
            eval buf_mem[full, root, cut + 1];
        };
    };
    eval buf_mem[full, buf_data[rel], buf_len[rel]];
    expr[fpath] = buf_cstr_copy[full];
    expr[fb] = read_file[fpath];
    if[fb != 0] {
        eval fe_note_input[fpath];
    };
    if[fb == 0] {
        eval sem_err["D039", args, msg_name["@embedFile: file not found: ", buf_data[full], buf_len[full], ""]];
        return set_ty[n, ty_error[]];
    };
    eval make_str_lit[n, buf_data[fb], buf_len[fb]];
    return check_expr[n, want];
}

// @fieldNames[S] (book 22.5): ["f1", "f2", ...] as array[str, N]
declare func[check_field_names(n[ptr], args[ptr], want[ptr])] return[ptr] {
    expr[t] = resolve_type[args];
    if[qword[t] != TY_STORE || qword[t + TC] == 0] {
        eval sem_err["S007", args, msg_types["@fieldNames needs a store, not ", t, "", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    expr[head] = fe_alloc[8];
    mut expr[m] = qword[qword[t + TC] + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            expr[sn] = fe_alloc[NODE_SIZE];
            eval fe_copy[sn, n, NODE_SIZE];
            op set[qword[sn + NNEXT]] = 0;
            eval make_str_lit[sn, qword[m + NA], qword[m + NB]];
            eval list_append[head, sn];
        };
        op set[m] = qword[m + NNEXT];
    };
    expr[nxt] = qword[n + NNEXT];
    op set[qword[n]] = N_ARRAYLIT;
    op set[qword[n + NA]] = qword[head];
    op set[qword[n + NB]] = 0;
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
    op set[qword[n + NNEXT]] = nxt;
    return check_expr[n, want];
}

// @typeInfo[T].size / .align / .kind (book 22.5), folded
declare func[check_type_info(n[ptr], obj[ptr], name[ptr], nlen[int])] return[ptr] {
    expr[t] = resolve_type[qword[obj + NB]];
    if[qword[t] == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    if[range_is[name, nlen, "size"] == 1 || range_is[name, nlen, "align"] == 1] {
        mut expr[v] = ty_size[t];
        if[range_is[name, nlen, "align"] == 1] {
            op set[v] = ty_align[t];
        };
        expr[b] = buf_new[24];
        eval buf_int[b, v];
        eval fold_int_text[n, buf_cstr_copy[b], 0];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "family"] == 1] {
        // the meta-type family (book 1.1)
        expr[fam] = meta_family_of[t];
        mut expr[fn0] = "none";
        if[fam != 0] {
            op set[fn0] = meta_name[fam];
        };
        eval make_str_lit[n, fn0, cstr_len[fn0]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "kind"] == 1] {
        expr[kn] = type_kind_name[t];
        eval make_str_lit[n, kn, cstr_len[kn]];
        return check_expr[n, 0];
    };
    eval sem_err["C029", n, msg_name["@typeInfo has size, align, and kind, not '", name, nlen, "'"]];
    return set_ty[n, ty_error[]];
}

declare func[type_kind_name(t[ptr])] return[ptr] {
    expr[k] = qword[t];
    if[k == TY_INT] { return "int"; };
    if[k == TY_BOOL] { return "bool"; };
    if[k == TY_CHAR] { return "char"; };
    if[k == TY_F32 || k == TY_F64] { return "float"; };
    if[k == TY_STR] { return "str"; };
    if[k == TY_CSTR] { return "cstr"; };
    if[k == TY_PTR || k == TY_RAWPTR] { return "ptr"; };
    if[k == TY_ARRAY] { return "array"; };
    if[k == TY_SLICE] { return "slice"; };
    if[k == TY_STORE] { return "store"; };
    if[k == TY_UNION] { return "union"; };
    if[k == TY_TUPLE] { return "tuple"; };
    if[k == TY_FUNC] { return "func"; };
    if[k == TY_CLOSURE] { return "closure"; };
    return "other";
}

// a call of a generator: its @ast expression, the parameters replaced by
// the argument expressions, takes the call's place and is checked there
// (book 22.4, 22.9); S062 when the generator returns no @ast expression
declare func[splice_call(n[ptr], fn[ptr], want[ptr])] return[ptr] {
    mut expr[tpl] = 0;
    expr[body] = qword[fn + NE];
    if[body != 0] {
        mut expr[st] = qword[body + NA];
        limit[][st != 0 && tpl == 0][] {
            if[qword[st] == N_RETURN && qword[st + NA] != 0 && qword[qword[st + NA]] == N_BLOCKEXPR] {
                expr[blk] = qword[qword[st + NA] + NA];
                expr[first] = qword[blk + NA];
                if[first != 0 && qword[first + NNEXT] == 0 && (qword[first] == N_EXPRSTMT || qword[first] == N_EVAL)] {
                    op set[tpl] = qword[first + NA];
                };
            };
            op set[st] = qword[st + NNEXT];
        };
    };
    if[tpl == 0] {
        eval sem_err["S062", n, msg_name["'", qword[fn + NA], qword[fn + NB], "' must return one @ast { expression }"]];
        return set_ty[n, ty_error[]];
    };
    expr[out] = ast_subst[tpl, qword[fn + NC], qword[n + NB]];
    expr[nxt] = qword[n + NNEXT];
    eval fe_copy[n, out, NODE_SIZE];
    op set[qword[n + NNEXT]] = nxt;
    return check_expr[n, want];
}

// the argument for parameter name (p, len), or 0
declare func[subst_arg(params[ptr], args[ptr], p[ptr], len[int])] return[ptr] {
    mut expr[pm] = params;
    mut expr[a] = args;
    limit[][pm != 0 && a != 0][] {
        if[mem_eq[qword[pm + NA], qword[pm + NB], p, len] == 1] {
            return a;
        };
        op set[pm] = qword[pm + NNEXT];
        op set[a] = qword[a + NNEXT];
    };
    return 0;
}

// a fresh, unchecked copy of expression n with parameters substituted
declare func[ast_subst(n[ptr], params[ptr], args[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[a] = subst_arg[params, args, qword[n + NA], qword[n + NB]];
        if[a != 0] {
            // the argument's own tree, fresh (its check rewrites nodes)
            return ast_subst[a, 0, 0];
        };
    };
    expr[c] = fe_alloc[NODE_SIZE];
    eval fe_copy[c, n, NODE_SIZE];
    op set[qword[c + NNEXT]] = 0;
    op set[qword[c + NTY]] = 0;
    if[k == N_IDENT || k == N_MEMBER || k == N_APPLY] {
        op set[qword[c + NE]] = 0;
        op set[qword[c + NF]] = 0;
    };
    if[k == N_BINARY] {
        op set[qword[c + NB]] = ast_subst[qword[n + NB], params, args];
        op set[qword[c + NC]] = ast_subst[qword[n + NC], params, args];
    } elif[k == N_UNARY] {
        op set[qword[c + NB]] = ast_subst[qword[n + NB], params, args];
    } elif[k == N_MEMBER || k == N_AS || k == N_EVALEXPR || k == N_ADDR || k == N_DEREF] {
        op set[qword[c + NA]] = ast_subst[qword[n + NA], params, args];
    } elif[k == N_APPLY || k == N_TUPLE || k == N_ARRAYLIT] {
        if[k == N_APPLY] {
            op set[qword[c + NA]] = ast_subst[qword[n + NA], params, args];
        };
        mut expr[slot_off] = NB;
        if[k != N_APPLY] {
            op set[slot_off] = NA;
        };
        expr[head] = fe_alloc[8];
        mut expr[x] = qword[n + slot_off];
        limit[][x != 0][] {
            eval list_append[head, ast_subst[x, params, args]];
            op set[x] = qword[x + NNEXT];
        };
        op set[qword[c + slot_off]] = qword[head];
    };
    return c;
}


// ── per-target declarations (book 25.3, 31.4) ───────────────────────────
// A function or op may be declared once per architecture, each with an
// `= @asm <arch>` or `= @sigil <arch>` body; the one for the target is
// kept and the others are dropped before any symbol is made.

declare func[other_arch_decl(d[ptr])] return[int] {
    if[d == 0 || (qword[d] != N_FUNC && qword[d] != N_OPDECL) || qword[d + NE] == 0] {
        return 0;
    };
    expr[st] = qword[qword[d + NE] + NA];
    if[st == 0 || qword[st + NNEXT] != 0 || qword[st] != N_EXPRSTMT || qword[st + NA] == 0 || qword[qword[st + NA]] != N_RAWBLOCK] {
        return 0;
    };
    expr[arch] = qword[qword[st + NA] + ND];
    if[arch == 0 || raw_arch_here[arch] == 1] {
        return 0;
    };
    return 1;
}

// the list at head without other targets' declarations
declare func[drop_other_arch_list(head[ptr])] return[void] {
    mut expr[prev] = 0;
    mut expr[it] = qword[head];
    limit[][it != 0][] {
        expr[nx] = qword[it + NNEXT];
        if[other_arch_decl[it] == 1] {
            if[prev == 0] {
                op set[qword[head]] = nx;
            } else {
                op set[qword[prev + NNEXT]] = nx;
            };
        } else {
            if[qword[it] == N_STORE] {
                eval drop_other_arch_list[it + NC];
            };
            op set[prev] = it;
        };
        op set[it] = nx;
    };
}

declare func[drop_other_arch()] return[void] {
    mut expr[m] = 0;
    limit[][m < sema_module_count[]][m += 1] {
        eval drop_other_arch_list[sema_module_prog[m] + NA];
    };
}

// ── match arms and termination (book 10.9.2, 10.13, S057) ─────────────

// W039: a bare identifier pattern binds (book 10.9.1), so a misspelled
// constant matches everything. Warn on an ALL-CAPS binding, which reads
// as a constant, and on any arm after an unguarded catch-all.
declare func[warn_match_arms(s[ptr])] return[void] {
    mut expr[arm] = qword[s + NB];
    mut expr[catchall] = 0;
    limit[][arm != 0][] {
        expr[pat] = qword[arm + NA];
        if[catchall != 0] {
            if[qword[catchall] == N_WILD] {
                eval diag_report[PH_WARNING, "W039", "This arm is unreachable: an earlier _ arm matches everything", qword[pat + NSRC], qword[pat + NPOS]];
            } else {
                eval diag_report[PH_WARNING, "W039", msg_name["This arm is unreachable: the earlier pattern '", qword[catchall + NA], qword[catchall + NB], "' is a binding that matches everything"], qword[pat + NSRC], qword[pat + NPOS]];
            };
            return;
        };
        mut expr[binds] = 0;
        if[qword[pat] == N_IDENT && (qword[pat + NFLAGS] & F_RAW) != 0 && qword[pat + NE] != 0] {
            op set[binds] = 1;
        };
        if[binds == 1 && name_is_caps[qword[pat + NA], qword[pat + NB]] == 1] {
            eval diag_report[PH_WARNING, "W039", msg_name["Pattern '", qword[pat + NA], qword[pat + NB], "' binds a new name: no constant of that name is in scope"], qword[pat + NSRC], qword[pat + NPOS]];
        };
        if[qword[arm + NB] == 0 && (qword[pat] == N_WILD || binds == 1)] {
            op set[catchall] = pat;
        };
        op set[arm] = qword[arm + NNEXT];
    };
}

// an identifier with an upper-case letter and no lower-case one (K_A, X)
declare func[name_is_caps(p[ptr], n[int])] return[int] {
    mut expr[upper] = 0;
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[c] = deref[p + i];
        if[c >= 97 && c <= 122] {
            return 0;
        };
        if[c >= 65 && c <= 90] {
            op set[upper] = 1;
        };
    };
    return upper;
}

// one match arm's body; returns the match's type so far. A match used
// as a value needs a value from every arm that does not leave: a block
// or an `if` is a statement (book 10.7, 10.12), so it is S006 there
// rather than an arm with no value in it
declare func[check_arm_body(body[ptr], want[ptr], result[ptr], is_value[int])] return[ptr] {
    expr[bk] = qword[body];
    mut expr[needs] = 0;
    if[is_value == 1 && ((want != 0 && qword[want] != TY_VOID) || (result != 0 && qword[result] != TY_VOID))] {
        op set[needs] = 1;
    };
    if[bk == N_BLOCK] {
        eval check_block[body];
        if[needs == 1 && block_terminates[body] == 0] {
            eval sem_err["S006", body, "A block arm yields no value: blocks are statements (book 10.12); write the value as the arm's expression"];
        };
        return result;
    };
    if[bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_GUARD || bk == N_HALT] {
        eval check_stmt[body];
        if[bk == N_GUARD && needs == 1] {
            eval sem_err["S006", body, "A guard statement does not produce a match-arm value"];
        };
        return result;
    };
    if[bk == N_SET || bk == N_OPSTMT || bk == N_EVAL] {
        eval check_stmt[body];
        if[needs == 1] {
            eval sem_err["S006", body, "A statement arm yields no value where the match needs one"];
        };
        return result;
    };
    if[bk == N_MATCH && is_value == 0] {
        // a match arm of a match statement is a statement too
        eval check_match[body, 0, 0];
        return result;
    };
    mut expr[w] = want;
    if[w == 0 && result != 0] {
        op set[w] = result;
    };
    expr[bt] = check_value[body, w];
    if[is_value == 0 || qword[bt] == TY_ERROR] {
        return result;
    };
    if[qword[bt] == TY_VOID && needs == 1] {
        if[bk == N_IF] {
            eval sem_err["S006", body, "An if arm yields no value: if is a statement (book 10.7); use a nested match or a mut binding"];
        } else {
            eval sem_err["S006", body, "This match arm yields no value where the match needs one"];
        };
        return result;
    };
    if[result == 0] {
        return bt;
    };
    if[qword[result] == TY_VOID && qword[bt] != TY_VOID] {
        eval sem_err["S006", body, msg_types["Match arm of type ", bt, " after an arm with no value (an if or a block is a statement, book 10.7)", ty_void[], ""]];
        return result;
    };
    if[assignable[bt, result] == 0] {
        eval sem_err["S006", body, msg_types["Match arm of type ", bt, " where ", result, " is expected"]];
    };
    return result;
}

declare func[stmt_terminates(s[ptr])] return[int] {
    expr[k] = qword[s];
    if[k == N_RETURN || k == N_HALT || k == N_BREAK || k == N_CONTINUE] {
        return 1;
    };
    if[k == N_EXPRSTMT && (qword[s + NFLAGS] & F_RAW) != 0] {
        // an implicit return
        return 1;
    };
    if[k == N_EXPRSTMT && qword[s + NA] != 0 && qword[qword[s + NA]] == N_MATCH] {
        // a match statement whose arms all return
        return stmt_terminates[qword[s + NA]];
    };
    if[k == N_BLOCK] {
        return block_terminates[s];
    };
    if[k == N_IF] {
        if[qword[s + NC] == 0] {
            return 0;
        };
        if[block_terminates[qword[s + NB]] == 0] {
            return 0;
        };
        expr[e] = qword[s + NC];
        if[qword[e] == N_IF] {
            return stmt_terminates[e];
        };
        return block_terminates[e];
    };
    if[k == N_LIMIT] {
        // limit[][][] without a break never falls through
        if[qword[s + NB] == 0 && contains_break[qword[s + ND]] == 0] {
            return 1;
        };
        return 0;
    };
    if[k == N_MATCH] {
        mut expr[arm] = qword[s + NB];
        if[arm == 0] {
            return 0;
        };
        limit[][arm != 0][] {
            expr[b] = qword[arm + NC];
            if[qword[b] == N_BLOCK] {
                if[block_terminates[b] == 0] {
                    return 0;
                };
            } elif[qword[b] == N_MATCH] {
                if[stmt_terminates[b] == 0] {
                    return 0;
                };
            } elif[qword[b] != N_RETURN && qword[b] != N_HALT && qword[b] != N_BREAK && qword[b] != N_CONTINUE] {
                return 0;
            };
            op set[arm] = qword[arm + NNEXT];
        };
        return 1;
    };
    return 0;
}

declare func[block_terminates(b[ptr])] return[int] {
    mut expr[s] = qword[b + NA];
    if[s == 0] {
        return 0;
    };
    limit[][qword[s + NNEXT] != 0][] {
        if[stmt_terminates[s] == 1] {
            return 1;
        };
        op set[s] = qword[s + NNEXT];
    };
    return stmt_terminates[s];
}

// does the loop body break out of this loop? (nested loops excluded)
declare func[contains_break(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_BREAK] {
        return 1;
    };
    if[k == N_EXPRSTMT] {
        return contains_break[qword[n + NA]];
    };
    if[k == N_LIMIT || k == N_OVER] {
        return 0;
    };
    if[k == N_BLOCK] {
        mut expr[s] = qword[n + NA];
        limit[][s != 0][] {
            if[contains_break[s] == 1] {
                return 1;
            };
            op set[s] = qword[s + NNEXT];
        };
        return 0;
    };
    if[k == N_IF] {
        if[contains_break[qword[n + NB]] == 1 || contains_break[qword[n + NC]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == N_GUARD] {
        return contains_break[qword[n + NB]];
    };
    if[k == N_MATCH] {
        mut expr[arm] = qword[n + NB];
        limit[][arm != 0][] {
            if[contains_break[qword[arm + NC]] == 1] {
                return 1;
            };
            op set[arm] = qword[arm + NNEXT];
        };
    };
    return 0;
}

// ── intrinsics, enum variants, refinement constants ────────────────────

// the compiler intrinsics of book 21.7 / 22.10; 0 when n is not one
declare func[check_intrinsic(n[ptr], want[ptr])] return[ptr] {
    expr[callee] = qword[n + NA];
    expr[args] = qword[n + NB];
    if[qword[callee] == N_APPLY] {
        // @fits[T][x]: does the constant x fit T?
        expr[an] = qword[callee + NA];
        if[range_is[qword[an + NA], qword[an + NB], "@fits"] == 0 || args == 0] {
            return 0;
        };
        expr[ft] = resolve_type[qword[callee + NB]];
        eval check_value[args, 0];
        if[eval_const[args] == 0] {
            eval sem_err["S052", args, "@fits needs a compile-time value"];
            return set_ty[n, ty_error[]];
        };
        mut expr[fits] = 1;
        if[qword[ft] == TY_INT && qword[ft + TA] <= 64] {
            op set[fits] = int_fits[sema_const_value[], qword[ft + TA], qword[ft + TB]];
        };
        expr[nxt] = qword[n + NNEXT];
        op set[qword[n]] = N_BOOL;
        op set[qword[n + NA]] = fits;
        op set[qword[n + NF]] = 0;
        op set[qword[n + NNEXT]] = nxt;
        return check_expr[n, want];
    };
    expr[cn] = qword[callee + NA];
    expr[cl] = qword[callee + NB];
    if[range_is[cn, cl, "@compileLog"] == 1] {
        // print at compile time (book 22.10)
        eval err_cstr["[Zork][CompileLog] "];
        mut expr[a] = args;
        limit[][a != 0][] {
            eval check_value[a, 0];
            if[qword[a] == N_STR && qword[a + NB] >= 2] {
                eval err_mem[qword[a + NA] + 1, qword[a + NB] - 2];
            } elif[eval_const[a] == 1] {
                eval err_int[sema_const_value[]];
            } else {
                eval err_cstr["<run-time value>"];
            };
            op set[a] = qword[a + NNEXT];
            if[a != 0] {
                eval err_cstr[" "];
            };
        };
        eval err_cstr["\n"];
        return set_ty[n, ty_void[]];
    };
    if[range_is[cn, cl, "@line"] == 1] {
        expr[lb] = buf_new[24];
        eval buf_int[lb, qword[n + NPOS] >> 24];
        eval fold_int_text[n, buf_cstr_copy[lb], 0];
        return check_expr[n, want];
    };
    if[range_is[cn, cl, "@file"] == 1] {
        expr[fp] = diag_source_path[qword[n + NSRC]];
        eval make_str_lit[n, fp, cstr_len[fp]];
        return check_expr[n, want];
    };
    if[range_is[cn, cl, "@embedFile"] == 1] {
        return check_embed[n, args, want];
    };
    if[range_is[cn, cl, "@fieldNames"] == 1 && args != 0] {
        return check_field_names[n, args, want];
    };
    mut expr[which] = 0;
    if[range_is[cn, cl, "@widthOf"] == 1] {
        op set[which] = 1;
    } elif[range_is[cn, cl, "@minVal"] == 1] {
        op set[which] = 2;
    } elif[range_is[cn, cl, "@maxVal"] == 1] {
        op set[which] = 3;
    };
    if[which == 0 || args == 0] {
        return 0;
    };
    expr[t] = resolve_type[args];
    if[qword[t] == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    mut expr[bits] = ty_size[t] * 8;
    mut expr[sgn] = 0;
    if[qword[t] == TY_INT] {
        op set[bits] = qword[t + TA];
        op set[sgn] = qword[t + TB];
    } elif[qword[t] == TY_BOOL] {
        op set[bits] = 1;
    } elif[qword[t] == TY_CHAR] {
        op set[bits] = 32;
    } elif[which != 1] {
        eval sem_err["S007", args, msg_types["@minVal / @maxVal need an integer type, not ", t, "", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    if[which == 1] {
        expr[wb] = buf_new[24];
        eval buf_int[wb, bits];
        eval fold_int_text[n, buf_cstr_copy[wb], 0];
    } elif[which == 2] {
        if[sgn == 0] {
            eval fold_int_text[n, "0", 0];
        } elif[bits == 64] {
            // -2^63 has no literal: -(2^63 - 1) - 1
            expr[nxt] = qword[n + NNEXT];
            expr[inner] = fe_alloc[NODE_SIZE];
            eval fe_copy[inner, n, NODE_SIZE];
            op set[qword[inner + NNEXT]] = 0;
            eval fold_int_text[inner, "9223372036854775807", 1];
            expr[one] = fe_alloc[NODE_SIZE];
            eval fe_copy[one, n, NODE_SIZE];
            op set[qword[one + NNEXT]] = 0;
            eval fold_int_text[one, "1", 0];
            op set[qword[n]] = N_BINARY;
            op set[qword[n + NA]] = T_MINUS;
            op set[qword[n + NB]] = inner;
            op set[qword[n + NC]] = one;
            op set[qword[n + ND]] = 0;
            op set[qword[n + NE]] = 0;
            op set[qword[n + NF]] = 0;
            op set[qword[n + NTY]] = 0;
            op set[qword[n + NNEXT]] = nxt;
        } else {
            // -(2^(bits-1)) = -((2^(bits-1) - 1) + 1)
            expr[mt] = pow2_minus1_text[bits - 1];
            expr[mb] = buf_new[64];
            eval buf_cstr[mb, mt];
            eval fold_int_text[n, inc_text[buf_cstr_copy[mb]], 1];
        };
    } else {
        mut expr[mx] = bits;
        if[sgn == 1] {
            op set[mx] = bits - 1;
        };
        eval fold_int_text[n, pow2_minus1_text[mx], 0];
    };
    return check_expr[n, want];
}

// the variants of an enum store / errset (payload: none, one type, or a
// tuple of several)
declare func[enum_variants(n[ptr])] return[void] {
    expr[t] = qword[n + NTY];
    if[qword[t + TB] != 0] {
        return;
    };
    mut expr[m] = qword[n + NC];
    limit[][m != 0][] {
        if[qword[m] == N_VARIANT] {
            if[union_find_named[t, qword[m + NA], qword[m + NB]] != 0] {
                eval sem_err["S042", m, msg_name["Duplicate variant '", qword[m + NA], qword[m + NB], "'"]];
            };
            mut expr[pay] = 0;
            expr[pl] = qword[m + NC];
            if[pl != 0] {
                if[qword[pl + NNEXT] == 0 && qword[pl] != N_PARAM] {
                    op set[pay] = resolve_type[pl];
                } else {
                    expr[head] = fe_alloc[8];
                    mut expr[x] = pl;
                    limit[][x != 0][] {
                        mut expr[xt] = 0;
                        if[qword[x] == N_PARAM] {
                            op set[xt] = resolve_type[qword[x + NC]];
                        } else {
                            op set[xt] = resolve_type[x];
                        };
                        eval list_append_ty[head, xt];
                        op set[x] = qword[x + NNEXT];
                    };
                    op set[pay] = ty_tuple[qword[head]];
                };
            };
            expr[v] = union_add_variant[t, qword[m + NA], qword[m + NB], pay];
            op set[qword[m + NSYM]] = v;
        };
        op set[m] = qword[m + NNEXT];
    };
}

// the decided truth of r on a constant value node, or -1 when it is not
// known at compile time
declare func[refine_const(r[ptr], v[ptr])] return[int] {
    expr[c] = qword[r + 8];
    if[c >= 6 && v != 0 && qword[v] == N_STR] {
        expr[b] = buf_new[qword[v + NB] + 4];
        eval decode_string[v, b];
        expr[bp] = buf_data[b];
        expr[bl] = buf_len[b];
        if[c == 6] { return bool_int[bl == 0]; };
        if[c == 7] { return bool_int[bl > 0]; };
        mut expr[i] = 0;
        limit[][i < bl][i += 1] {
            expr[ch] = deref[bp + i];
            if[c == 8 && ch >= 128] { return 0; };
            if[c == 10 && (ch < 32 || ch == 127)] { return 0; };
        };
        // utf8_valid: a literal decodes as written
        return 1;
    };
    if[c >= 1 && c <= 5 && eval_const[v] == 1] {
        expr[x] = sema_const_value[];
        if[c == 1] { return bool_int[x > 0]; };
        if[c == 2] { return bool_int[x >= 0]; };
        if[c == 3] { return bool_int[x % 2 == 0]; };
        mut expr[pr] = 1;
        if[x < 2] {
            op set[pr] = 0;
        };
        mut expr[dv] = 2;
        limit[][pr == 1 && dv * dv <= x][dv += 1] {
            if[x % dv == 0] {
                op set[pr] = 0;
            };
        };
        if[c == 4] { return pr; };
        return bool_int[x > 1 && pr == 0];
    };
    if[qword[r + 16] != 0 && eval_const[v] == 1] {
        // a user predicate on a constant: run it at compile time
        expr[d] = qword[r + 16];
        expr[call] = mk_call1[qword[d + NA], qword[d + NB], v, v];
        expr[ct] = check_value[call, 0];
        return cte_try_bool[call];
    };
    return 0 - 1;
}

// ── comparison diagnostics (book 3.3.2, 4.3) ────────────────────────────

// S004 for a comparison of two types that do not unify, with the usual fix
declare func[compare_err(n[ptr], lt[ptr], rt[ptr])] return[void] {
    mut expr[hint] = "";
    if[(ty_is_byte[lt] == 1 && qword[rt] == TY_CHAR) || (qword[lt] == TY_CHAR && ty_is_byte[rt] == 1)] {
        op set[hint] = ": a str element is a byte, so compare it with a byte literal (b'x'), or convert with `as char`";
    } elif[qword[lt] == TY_INT && qword[rt] == TY_INT && qword[lt + TB] != qword[rt + TB]] {
        op set[hint] = ": signedness never changes implicitly, so convert one side with `as` (book 3.3.2)";
    };
    eval sem_err["S004", n, msg_types["Cannot compare ", lt, " with ", rt, hint]];
}

// u8, the type of a str element and of a byte literal b'x'
declare func[ty_is_byte(t[ptr])] return[int] {
    if[qword[t] == TY_INT && qword[t + TA] == 8 && qword[t + TB] == 0] {
        return 1;
    };
    return 0;
}
