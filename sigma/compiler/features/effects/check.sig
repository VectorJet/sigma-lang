/*
 * features/effects/check — declared effect sets and import grants (book
 * 17.9.4, 18.5.8).
 *
 * After effects_solve: a function's inferred set must fit its effect[...]
 * clause (S125), and code may use a declaration of an imported module only
 * when the import's `with` list covers that declaration's effects (C066). The
 * declaring module decides, so an op of an imported type and a re-exported
 * function answer to the import they came through. `state` is not checked
 * against a grant: a module's globals are its own.
 */

use[AK_PERFORM, F_INTERNC, F_STACKENV, F_UNSAFE_USED from defs];
use[N_CLOSURE, N_DEFAULTS, N_FUNC, N_MEMBER from syntax];
use[buf_cstr, buf_cstr_copy, buf_mem, buf_new, cstr_at, cstr_eq, fe_alloc, range_is from rt];
use[node_f, node_flags, node_kind, node_next, node_set_flags, node_src from node];
use[vec_at, vec_len, vec_new, vec_push from util];
use[use_import_graph from sigma::compiler::core::hooks];
use[zork_note, zork_ref, zork_symbol, zork_what from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[sema_module_count, sema_module_name, sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[program_items from sigma::compiler::features::declarations::ast];
use[member_name, member_name_len from sigma::compiler::features::expressions::ast];
use[func_name, func_name_len from sigma::compiler::features::functions::ast];
use[use_grant, use_is_header, use_module from sigma::compiler::features::use::ast];
use[closure_arm from sigma::compiler::features::effects::handle];
use[effect_clause, effect_entries, effect_includes from sigma::compiler::features::effects::ast];
use[
    EF_IO,
    EF_STATE,
    effect_abort_bits,
    effect_bits,
    effect_cover,
    effect_op_bits,
    effect_set_text,
    from sigma::compiler::features::effects::sets
];
use[
    as_effect_record,
    effect_is_call,
    effect_note,
    effect_of_decl,
    effect_of_use,
    effect_record,
    effect_record_of,
    effect_records,
    effect_vouches,
    effects_solve,
    from sigma::compiler::features::effects::infer
];
use[effects_have_ops from sigma::compiler::features::effects::sets];
use[effect_list_len from sigma::compiler::features::effects::infer];

mut G_grants: i64     = 0; // vec of the use nodes that import a module
mut G_restricted: i64 = 0; // 1: some use has a `with` list
mut G_strict_of: i64  = 0; // the module G_strict answers for, + 1
mut G_strict: i64     = 0;
mut G_graph: i64      = 0; // the import graph, once a re-export needs it

export func effect_grants_reset[] {
    set G_grants     = 0;
    set G_restricted = 0;
    set G_strict_of  = 0;
    set G_graph      = 0;
    set G_io_uses    = 0;
    set G_markers    = 0;
}

// does module m say defaults[capabilities]?
func module_strict[m: i64] return[bool] {
    if[G_strict_of == m +% 1] {
        return G_strict == 1;
    };
    set G_strict_of = m +% 1;
    set G_strict    = 0;
    mut it: i64     = program_items[sema_module_prog[m]];
    limit[it != 0] {
        if[node_kind[it] == N_DEFAULTS && (node_flags[it] & 4) != 0] {
            set G_strict = 1;
        };
        set it = node_next[it];
    };
    return G_strict == 1;
}

// use declaration n imports a module: remember what it grants
export func effect_grant_use[n: i64] {
    if[G_grants == 0] {
        set G_grants = vec_new[];
    };
    vec_push[G_grants, cstr_at[n]];
    if[use_grant[n] != 0] {
        // its names are looked up once every use is bound: it may import
        // the effect it grants (use[audit, note from lib with audit])
        set G_restricted = 1;
    } elif[use_is_header[n] == 0 && module_strict[node_src[n]]] {
        zork_ref["18.5.8"];
        zork_what["import"];
        sem_err[
            "C067",
            n,
            "This module has defaults[capabilities]: say what the import may do (with none, or with io, net)",
        ];
    };
}

// the first graph edge path from module a to module b?
func module_reaches[a: i64, b: i64] return[bool] {
    if[G_graph == 0] {
        set G_graph = use_import_graph[];
    };
    expr n    = sema_module_count[];
    expr seen = fe_alloc[(n +% 1) *% 8];
    expr todo = vec_new[];
    vec_push[todo, cstr_at[a]];
    mut i: i64 = 0;
    limit[i < vec_len[todo]][i +%= 1] {
        expr m = vec_at[todo, i];
        if[m == b] {
            return true;
        };
        expr es    = slot_at[G_graph, m];
        mut j: i64 = 0;
        limit[es != 0 && j < vec_len[es]][j +%= 1] {
            expr t = vec_at[es, j];
            if[slot_at[seen, t] == 0] {
                slot_put[seen, t, 1];
                vec_push[todo, cstr_at[t]];
            };
        };
    };
    return false;
}

func slot_at[p: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p +% i *% 8, rawptr], i64];
    };
}

func slot_put[p: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[p +% i *% 8, rawptr], i64] = v;
    };
}

/*
 * what module m may have module t do: the union of its grants for t, or -1
 * when an import of t is unrestricted. A module m does not import itself is
 * covered by the imports it is reached through.
 */
func grant_of[m: i64, t: i64] return[i64] {
    mut b: i64      = 0;
    mut direct: i64 = 0;
    mut i: i64      = 0;
    limit[i < vec_len[G_grants]][i +%= 1] {
        expr u = vec_at[G_grants, i];
        if[node_src[u] == m && use_module[u] -% 1 == t] {
            if[use_grant[u] == 0] {
                return 0 -% 1;
            };
            set direct = 1;
            set b      = b | effect_bits[use_grant[u], m];
        };
    };
    if[direct == 1] {
        return effect_cover[b];
    };
    set i = 0;
    limit[i < vec_len[G_grants]][i +%= 1] {
        expr u = vec_at[G_grants, i];
        if[node_src[u] == m && module_reaches[use_module[u] -% 1, t]] {
            if[use_grant[u] == 0] {
                return 0 -% 1;
            };
            set direct = 1;
            set b      = b | effect_bits[use_grant[u], m];
        };
    };
    if[direct == 0] {
        return 0 -% 1;
    };
    return effect_cover[b];
}

func decl_name_to[b: i64, d: i64, m: i64] {
    if[node_kind[d] == N_CLOSURE] {
        buf_cstr[b, "a closure"];
        return;
    };
    if[node_src[d] != m] {
        buf_cstr[b, sema_module_name[node_src[d]]];
        buf_cstr[b, "::"];
    };
    buf_mem[b, func_name[d], func_name_len[d]];
}

/*
 * how function d comes to have an effect of `want`: the shortest call chain
 * from it to code that has one, as `f -> g -> h` -> 1, or 0 when d itself
 * does. The chain stops at a declaration this unit did not infer.
 */
func chain_to[b: i64, d: i64, want: i64] return[i64] {
    expr r0 = effect_record_of[d];
    if[r0 == 0 || effect_clause[d] != 0 || (as_effect_record[r0].local & want) != 0] {
        return 0;
    };
    expr n     = vec_len[effect_records[]];
    expr from0 = fe_alloc[(n +% 1) *% 8]; // the record a search reached each from, + 1
    expr todo  = vec_new[];
    vec_push[todo, cstr_at[r0]];
    slot_put[from0, as_effect_record[r0].index, 0 -% 1];
    mut i: i64 = 0;
    limit[i < vec_len[todo]][i +%= 1] {
        expr r     = as_effect_record[vec_at[todo, i]];
        mut c: i64 = 0;
        limit[c < effect_list_len[r.calls]][c +%= 3] {
            expr e = vec_at[r.calls, c];
            expr t = effect_record_of[e];
            if[(effect_cover[effect_of_use[e]] & want & (0 -% 1 -% vec_at[r.calls, c +% 2])) == 0] {
                continue;
            };
            if[t == 0 || effect_clause[e] != 0 || (as_effect_record[t].local & want) != 0] {
                // found: r's path back to d, then e
                chain_back[b, r.index, from0, node_src[d]];
                if[node_kind[e] != N_CLOSURE] {
                    buf_cstr[b, " -> "];
                    decl_name_to[b, e, node_src[d]];
                };
                return 1;
            };
            if[slot_at[from0, as_effect_record[t].index] == 0] {
                slot_put[from0, as_effect_record[t].index, r.index +% 1];
                vec_push[todo, cstr_at[t]];
            };
        };
    };
    return 0;
}

func chain_back[b: i64, k: i64, from0: i64, m: i64] {
    expr p = slot_at[from0, k];
    if[p > 0] {
        chain_back[b, p -% 1, from0, m];
        buf_cstr[b, " -> "];
    };
    decl_name_to[b, as_effect_record[vec_at[effect_records[], k]].fn, m];
}

// the note under a report on d: for each effect of `want`, the calls that
// lead to it, effects with the same chain together
func note_chain[d: i64, want: i64] {
    mut left: i64 = want;
    expr t        = buf_new[160];
    mut some: i64 = 0;
    limit[left != 0] {
        expr one = left & (0 -% left);
        expr b   = buf_new[128];
        expr has = chain_to[b, d, one];
        expr bt  = cstr_at[buf_cstr_copy[b]];
        // the others this chain explains too
        mut same: i64 = one;
        mut rest: i64 = left & (0 -% 1 -% one);
        limit[rest != 0] {
            expr o  = rest & (0 -% rest);
            expr ob = buf_new[128];
            if[chain_to[ob, d, o] == has && cstr_eq[buf_cstr_copy[ob], bt] == 1] {
                set same = same | o;
            };
            set rest = rest & (0 -% 1 -% o);
        };
        set left = left & (0 -% 1 -% same);
        if[has == 1] {
            if[some == 1] {
                buf_cstr[t, "; "];
            };
            set some = 1;
            buf_cstr[t, effect_set_text[same]];
            buf_cstr[t, " comes from "];
            buf_cstr[t, bt];
        };
    };
    if[some == 1] {
        zork_note[cstr_at[buf_cstr_copy[t]]];
    };
}

// S125: record r has effects its function's clause leaves out
func check_declared[r: ptr[effect_record]] {
    expr c     = effect_clause[r.fn];
    expr allow = effect_cover[effect_bits[effect_entries[c], node_src[r.fn]]];
    expr over_ = r.solved & (0 -% 1 -% allow);
    if[over_ == 0] {
        return;
    };
    // where: its own code, or a call
    mut at: i64 = c;
    mut d: i64  = 0;
    mut i: i64  = 0;
    limit[i < effect_list_len[r.where] && at == c][i +%= 2] {
        if[(vec_at[r.where, i] & over_) != 0] {
            set at = vec_at[r.where, i +% 1];
        };
    };
    set i = 0;
    limit[i < effect_list_len[r.calls] && at == c][i +%= 3] {
        if[(effect_cover[effect_of_use[vec_at[r.calls, i]]] & over_ & (0 -% 1 -% vec_at[r.calls, i +% 2])) != 0] {
            set d  = vec_at[r.calls, i];
            set at = vec_at[r.calls, i +% 1];
        };
    };
    expr b = buf_new[160];
    buf_cstr[b, "'"];
    buf_mem[b, func_name[r.fn], func_name_len[r.fn]];
    buf_cstr[b, "' declares effect["];
    buf_cstr[b, effect_set_text[effect_bits[effect_entries[c], node_src[r.fn]]]];
    buf_cstr[b, "] but this has "];
    buf_cstr[b, effect_set_text[over_]];
    if[d != 0 && at != d] {
        note_chain[d, over_];
    };
    zork_ref["17.9.4"];
    zork_what["function body"];
    zork_symbol[cstr_at[func_name[r.fn]], func_name_len[r.fn]];
    if[at == 0] {
        set at = c;
    };
    sem_err["S125", at, cstr_at[buf_cstr_copy[b]]];
}

// C066: each use in list `uses` of record r of another module's declaration
func check_grants[r: ptr[effect_record], uses: i64] {
    mut last: i64  = 0 -% 1; // the module `allow` answers for
    mut allow: i64 = 0;
    mut i: i64     = 0;
    limit[i < effect_list_len[uses]][i +%= 3] {
        expr d = vec_at[uses, i];
        expr t = node_src[d];
        if[t == r.module || node_kind[d] == N_CLOSURE] {
            continue;
        };
        if[t != last] {
            set last  = t;
            set allow = grant_of[r.module, t];
        };
        expr over_ = effect_of_decl[d] & (0 -% 1 -% (allow | EF_STATE));
        if[allow == 0 -% 1 || over_ == 0] {
            continue;
        };
        expr b = buf_new[160];
        buf_cstr[b, "'"];
        buf_mem[b, func_name[d], func_name_len[d]];
        buf_cstr[b, "' has "];
        buf_cstr[b, effect_set_text[over_]];
        buf_cstr[b, ", which the import of "];
        buf_cstr[b, sema_module_name[t]];
        buf_cstr[b, " does not grant"];
        note_chain[d, over_];
        zork_ref["18.5.8"];
        zork_what["import"];
        zork_symbol[cstr_at[func_name[d]], func_name_len[d]];
        sem_err["C066", vec_at[uses, i +% 1], cstr_at[buf_cstr_copy[b]]];
    };
}

// the first use in record r that brings in an effect of `want` -> its node
func use_with[r: ptr[effect_record], want: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < effect_list_len[r.where]][i +%= 2] {
        if[(vec_at[r.where, i] & want) != 0] {
            return vec_at[r.where, i +% 1];
        };
    };
    set i = 0;
    limit[i < effect_list_len[r.calls]][i +%= 3] {
        if[(effect_cover[effect_of_use[vec_at[r.calls, i]]] & want & (0 -% 1 -% vec_at[r.calls, i +% 2])) != 0] {
            return vec_at[r.calls, i +% 1];
        };
    };
    return r.fn;
}

func handler_err[code: cstr, at: i64, before: cstr, bits: i64, after: cstr] {
    expr b = buf_new[128];
    buf_cstr[b, before];
    buf_cstr[b, effect_set_text[bits]];
    buf_cstr[b, after];
    zork_ref["17.9.5"];
    zork_what["effect"];
    sem_err[code, at, cstr_at[buf_cstr_copy[b]]];
}

/*
 * S126 and S129: an effect with operations needs its handler wherever the
 * function runs. A function is given its handlers by the code that calls it,
 * so one cannot be a plain function value, a closure that outlives the frame
 * its handlers live in, or an entry point; and a function an abort can leave
 * through says so in its effect[...] clause.
 */
func check_handlers[r: ptr[effect_record]] {
    if[!effects_have_ops[]] {
        return;
    };
    mut i: i64 = 0;
    limit[i < effect_list_len[r.where]][i +%= 2] {
        expr n = vec_at[r.where, i +% 1];
        if[node_kind[n] == N_MEMBER && node_f[n] == AK_PERFORM && !effect_is_call[n]] {
            zork_ref["17.9.5"];
            zork_what["effect"];
            sem_err["S126", n, "An operation is performed by calling it: it is not a value"];
            return;
        };
    };
    set i = 0;
    limit[i < effect_list_len[r.calls]][i +%= 3] {
        expr d   = vec_at[r.calls, i];
        expr n   = vec_at[r.calls, i +% 1];
        expr ops = effect_op_bits[effect_cover[effect_of_use[d]]];
        if[ops != 0] {
            if[node_kind[d] == N_CLOSURE] {
                if[closure_arm[d] == 0 && (node_flags[d] & F_STACKENV) == 0] {
                    handler_err[
                        "S126",
                        n,
                        "This closure uses the handler of ",
                        ops,
                        ", so it must be passed straight to a noescape parameter: elsewhere it could outlive the handler",
                    ];
                    return;
                };
            } elif[!effect_is_call[n]] {
                handler_err[
                    "S126",
                    n,
                    "A function that needs a handler for ",
                    ops,
                    " cannot be a value: wrap the call in a closure where the handler is in scope",
                ];
                return;
            };
        };
    };
    set i = 0;
    limit[i < effect_list_len[r.deferred]][i +%= 3] {
        expr ab = effect_abort_bits[effect_cover[effect_of_use[vec_at[
            r.deferred,
            i,
        ]]] & (0 -% 1 -% vec_at[r.deferred, i +% 2])];
        if[ab != 0] {
            handler_err[
                "S129",
                vec_at[
                    r.deferred,
                    i +% 1,
                ],
                "A defer cannot use ",
                ab,
                ": its handler may abort, and the defers are what an abort runs",
            ];
            return;
        };
    };
    expr ops = effect_op_bits[r.solved];
    if[ops == 0] {
        return;
    };
    if[r.fn == 0 || (node_kind[r.fn] == N_FUNC && range_is[func_name[r.fn], func_name_len[r.fn], "main"] == 1)] {
        expr at    = use_with[r, ops];
        mut d: i64 = 0;
        set i      = 0;
        limit[i < effect_list_len[r.calls]][i +%= 3] {
            if[vec_at[r.calls, i +% 1] == at] {
                set d = vec_at[r.calls, i];
            };
        };
        if[d != 0] {
            note_chain[d, ops];
        };
        handler_err["S126", at, "Nothing handles ", ops, ": wrap this in handle { ... } with { ... }"];
        return;
    };
    if[(node_flags[r.fn] & F_INTERNC) != 0 && node_kind[r.fn] == N_FUNC] {
        handler_err["S126", use_with[r, ops], "A function C calls must handle ", ops, " itself"];
        return;
    };
    expr ab = effect_abort_bits[r.solved];
    if[ab == 0] {
        return;
    };
    if[node_kind[r.fn] == N_CLOSURE] {
        handler_err[
            "S129",
            use_with[
                r,
                ab,
            ],
            "A closure cannot use ",
            ab,
            ", whose handler may abort: an abort cannot leave through the code that calls the closure, so handle the effect inside it",
        ];
        return;
    };
    if[effect_clause[r.fn] == 0] {
        expr b = buf_new[96];
        buf_cstr[b, "'"];
        buf_mem[b, func_name[r.fn], func_name_len[r.fn]];
        buf_cstr[b, "' uses "];
        handler_err[
            "S129",
            use_with[
                r,
                ab,
            ],
            cstr_at[buf_cstr_copy[b]],
            ab,
            ", whose handler may abort and leave it, so it must say so: list the effect in its effect[...]",
        ];
    };
}

// a vouched use still needs its handlers: only the clause can bring them in
func check_vouched[r: ptr[effect_record]] {
    if[effect_list_len[r.vouched] == 0] {
        return;
    };
    expr have  = effect_cover[effect_bits[effect_entries[effect_clause[r.fn]], node_src[r.fn]]];
    mut i: i64 = 0;
    limit[i < effect_list_len[r.vouched]][i +%= 3] {
        expr ops  = effect_op_bits[effect_cover[effect_of_use[vec_at[r.vouched, i]]]];
        expr miss = ops & (0 -% 1 -% (have | vec_at[r.vouched, i +% 2]));
        if[miss != 0] {
            handler_err[
                "S126",
                vec_at[
                    r.vouched,
                    i +% 1,
                ],
                "@unsafe cannot vouch for ",
                miss,
                ": the call needs its handler, so list it in effect[...] or handle it here",
            ];
            return;
        };
    };
}

mut G_markers: i64 = 0; // vec of the effect declarations that include others

// effect declaration d is resolved: its includes are looked up once every
// module's names are bound
export func effect_declared[d: i64] {
    if[effect_includes[d] == 0] {
        return;
    };
    if[G_markers == 0] {
        set G_markers = vec_new[];
    };
    vec_push[G_markers, cstr_at[d]];
}

mut G_io_uses: i64 = 0; // vec of [member node, using module, io module]

// io::print and the other io builtins are no declarations of the module
// they are named through, but its import decides whether they may be used
export func effect_io_builtin[n: i64, using: i64, target: i64] {
    effect_note[EF_IO, n];
    if[G_io_uses == 0] {
        set G_io_uses = vec_new[];
    };
    vec_push[G_io_uses, cstr_at[n]];
    vec_push[G_io_uses, cstr_at[using]];
    vec_push[G_io_uses, cstr_at[target]];
}

func check_io_builtins[] {
    mut i: i64 = 0;
    limit[G_io_uses != 0 && i < vec_len[G_io_uses]][i +%= 3] {
        expr n     = vec_at[G_io_uses, i];
        expr allow = grant_of[vec_at[G_io_uses, i +% 1], vec_at[G_io_uses, i +% 2]];
        if[allow != 0 -% 1 && (allow & EF_IO) == 0] {
            zork_ref["18.5.8"];
            zork_what["import"];
            zork_symbol[cstr_at[member_name[n]], member_name_len[n]];
            sem_err[
                "C066",
                n,
                msg_name[
                    "'",
                    member_name[n],
                    member_name_len[n],
                    "' has io, which the import of this io module does not grant",
                ],
            ];
        };
    };
}

// an @unsafe { } block that vouched for more than the clause says is needed
// (nit needless-unsafe reports the others)
func mark_vouching_blocks[] {
    expr v     = effect_vouches[];
    mut i: i64 = 0;
    limit[i < effect_list_len[v]][i +%= 5] {
        expr block = vec_at[v, i];
        expr r     = as_effect_record[vec_at[v, i +% 1]];
        mut b: i64 = vec_at[v, i +% 2];
        if[vec_at[v, i +% 3] == 1] {
            set b = effect_cover[effect_of_use[b]];
        };
        expr have = effect_cover[effect_bits[effect_entries[effect_clause[r.fn]], node_src[r.fn]]];
        // operations need their handlers checked, which only the block waives
        if[(b & (0 -% 1 -% (have | vec_at[v, i +% 4]))) != 0 || effect_op_bits[b] != 0] {
            node_set_flags[block, node_flags[block] | F_UNSAFE_USED];
        };
    };
}

// every body is checked: solve, then hold each set to what was declared
export func effects_check[] {
    effects_solve[];
    mut i: i64 = 0;
    limit[G_markers != 0 && i < vec_len[G_markers]][i +%= 1] {
        effect_bits[effect_includes[vec_at[G_markers, i]], node_src[vec_at[G_markers, i]]];
    };
    expr all = effect_records[];
    if[all == 0] {
        return;
    };
    set i = 0;
    limit[G_restricted == 1 && i < vec_len[G_grants]][i +%= 1] {
        // an unknown name is reported here, once
        expr u = vec_at[G_grants, i];
        effect_bits[use_grant[u], node_src[u]];
    };
    if[zork_error_count[] > 0] {
        return;
    };
    if[G_restricted == 1] {
        check_io_builtins[];
    };
    mark_vouching_blocks[];
    set i = 0;
    limit[i < vec_len[all]][i +%= 1] {
        expr r = as_effect_record[vec_at[all, i]];
        if[r.fn != 0 && node_kind[r.fn] != N_CLOSURE && effect_clause[r.fn] != 0] {
            check_declared[r];
            check_vouched[r];
        };
        check_handlers[r];
        if[G_restricted == 1] {
            check_grants[r, r.calls];
            check_grants[r, r.vouched];
        };
    };
}
