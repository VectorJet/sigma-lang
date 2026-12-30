/*
 * features/effects/infer — which effects each function has (book 17.9.4).
 *
 * The checker reports every use of something with an effect as it resolves
 * it: a function or op it names (an edge), a mutable global, an io builtin, a
 * closure's environment. Each lands in the record of the function being
 * checked, so bodies are not walked a second time and closures, defers and
 * contracts count toward the function they are written in. effects_solve
 * then takes the least sets that satisfy every edge.
 *
 * An effect travels with the value that carries it: naming a function as a
 * value, writing a closure or taking the address of a store that implements
 * an interface charges the function that does so, and a call through a
 * function value adds nothing.
 *
 * What an edge contributes: the callee's effect[...] clause; else none for a
 * pure function, `ffi` for a foreign one, `raw` for an @asm or @sigil body
 * that can leave the program, the inferred set for a function of this unit,
 * and none for a declaration read from an interface, which writes every
 * non-empty set out.
 */

use[
    AK_CALL,
    F_FOREIGN,
    F_PURE,
    F_STACKENV,
    SF_MUT,
    SK_FUNC,
    SK_GLOBAL,
    SK_OP,
    from defs
];
use[N_APPLY, N_CLOSURE, N_CONSTRAINT, N_FUNC, N_OPDECL from syntax];
use[byte_at, cstr_at, fe_alloc, fe_fn_begin, fe_fn_end, fe_perm_begin, fe_perm_end, str_of from rt];
use[node_binding, node_f, node_flags, node_kind, node_next, node_src, node_symbol from node];
use[vec_at, vec_len, vec_new, vec_push, vec_put from util];
use[as_sym, sym_some from records];
use[gget_G_fn, gget_G_unsafe_depth, scc_of, unsafe_block_used from sigma::compiler::core::hooks];
use[cur_module from sigma::compiler::infrastructure::types::scope];
use[gget_G_defer, gget_G_unsafe_block from sigma::compiler::infrastructure::sema::statements];
use[apply_callee from sigma::compiler::features::expressions::ast];
use[raw_body from sigma::compiler::features::asm::check];
use[rawblock_raw, rawblock_raw_len from sigma::compiler::features::asm::ast];
use[closure_captures from sigma::compiler::features::closures::ast];
use[store_members from sigma::compiler::features::declarations::ast];
use[closure_arm from sigma::compiler::features::effects::handle];
use[effect_clause, effect_entries from sigma::compiler::features::effects::ast];
use[
    EF_ALLOC,
    EF_FFI,
    EF_RAW,
    EF_STATE,
    effect_bits,
    effect_cover,
    effect_decl_bit,
    effects_reset,
    from sigma::compiler::features::effects::sets
];
use[F_CALLEE, F_EFFECT, F_RAWBODY from defs];
use[func_body from sigma::compiler::features::functions::ast];

// a function of the unit (or a module's initializers, fn = 0)
export store effect_record {
    public mut fn:     i64;   // the N_FUNC / N_OPDECL node, or 0
    public mut module: i64;
    public mut local:  i64;   // the effects its own code has
    public mut where:  i64;   // vec of [bits, node]: where they come from
    public mut calls:  i64;   // vec of [declaration, node, handled]: what it names; the
    // effects a handler around the node answers do not get out
    public mut deferred: i64; // as calls, for uses inside a defer
    public mut vouched:  i64; // as calls, but the effect[...] clause answers for them
    public mut solved:   i64; // the solved set
    public mut index:    i64;
}

mut G_er_all: i64  = 0; // vec of effect_record
mut G_er_last: i64 = 0; // the record notes go to now
mut G_er_tab: i64  = 0; // declaration node -> record, open addressing
mut G_er_cap: i64  = 0;

export func as_effect_record[h: i64] return[ptr[effect_record]] {
    @unsafe {
        return bitcast[h, ptr[effect_record]];
    };
}

func word_at[p: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p +% i *% 8, rawptr], i64];
    };
}

func word_put[p: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[p +% i *% 8, rawptr], i64] = v;
    };
}

func record_slot[key: i64] return[i64] {
    mut i: i64 = (key >> 4) & (G_er_cap -% 1);
    limit {
        expr r = word_at[G_er_tab, i];
        if[r == 0 || record_key[r] == key] {
            return i;
        };
        set i = (i +% 1) & (G_er_cap -% 1);
    };
    return 0;
}

// a function is its node; a module's initializers its (small) number
func record_key[r: i64] return[i64] {
    if[as_effect_record[r].fn != 0] {
        return as_effect_record[r].fn;
    };
    return (as_effect_record[r].module +% 1) << 4;
}

func record_grow[] {
    expr old  = G_er_tab;
    expr ocap = G_er_cap;
    if[ocap == 0] {
        set G_er_cap = 1024;
    } else {
        set G_er_cap = ocap *% 2;
    };
    set G_er_tab = fe_alloc[G_er_cap *% 8];
    mut i: i64   = 0;
    limit[i < ocap][i +%= 1] {
        expr r = word_at[old, i];
        if[r != 0] {
            word_put[G_er_tab, record_slot[record_key[r]], r];
        };
    };
}

// the record of function fn, or 0
export func effect_record_of[fn: i64] return[i64] {
    if[G_er_cap == 0 || fn == 0] {
        return 0;
    };
    return word_at[G_er_tab, record_slot[fn]];
}

// the record of what is being checked now
mut G_er_fn: i64 = 0; // the function G_er_last is the record of

func record_now[] return[i64] {
    expr fn = gget_G_fn[];
    if[fn != 0 && fn == G_er_fn] {
        return G_er_last;
    };
    return record_for[fn];
}

func record_for[fn: i64] return[i64] {
    expr m      = cur_module[];
    set G_er_fn = fn;
    if[G_er_all == 0] {
        set G_er_all = vec_new[];
    };
    if[(vec_len[G_er_all] +% 1) *% 2 > G_er_cap] {
        record_grow[];
    };
    mut key: i64 = fn;
    if[fn == 0] {
        set key = (m +% 1) << 4;
    };
    expr at = record_slot[key];
    expr r  = word_at[G_er_tab, at];
    if[r != 0] {
        set G_er_last = r;
        return r;
    };
    expr n         = fe_alloc[sizeof[effect_record] as i64];
    expr e         = as_effect_record[n];
    set e.fn       = fn;
    set e.module   = m;
    set e.local    = 0;
    set e.where    = 0;
    set e.vouched  = 0;
    set e.deferred = 0;
    set e.calls    = 0;
    set e.solved   = 0;
    set e.index    = vec_len[G_er_all];
    vec_push[G_er_all, cstr_at[n]];
    word_put[G_er_tab, at, n];
    set G_er_last = n;
    return n;
}

mut G_handled: i64 = 0; // the effects the handlers around the code being checked answer

export func effect_handled[] return[i64] {
    return G_handled;
}

export func effect_set_handled[b: i64] {
    set G_handled = b;
}

mut G_defer_handled: i64 = 0; // those of the handlers inside the innermost defer

export func effect_defer_handled[] return[i64] {
    return G_defer_handled;
}

export func effect_set_defer_handled[b: i64] {
    set G_defer_handled = b;
}

func deferred_push[v: i64, d: i64, n: i64] {
    vec_push[v, cstr_at[d]];
    vec_push[v, cstr_at[n]];
    vec_push[v, cstr_at[G_defer_handled]];
}

// a record's lists are made when something goes in: most stay empty
func list_of[v: i64] return[i64] {
    if[v == 0] {
        return vec_new[];
    };
    return v;
}

// the length of a record's list
export func effect_list_len[v: i64] return[i64] {
    if[v == 0] {
        return 0;
    };
    return vec_len[v];
}

func edge_push[v: i64, d: i64, n: i64] {
    vec_push[v, cstr_at[d]];
    vec_push[v, cstr_at[n]];
    vec_push[v, cstr_at[G_handled]];
}

// member node n names an operation of effect declaration d
export func effect_performs[d: i64, n: i64] {
    expr r      = as_effect_record[record_now[]];
    expr b      = effect_decl_bit[d] & (0 -% 1 -% G_handled);
    set r.local = r.local | b;
    set r.where = list_of[r.where];
    vec_push[r.where, cstr_at[b]];
    vec_push[r.where, cstr_at[n]];
    if[gget_G_defer[] > 0] {
        set r.deferred = list_of[r.deferred];
        deferred_push[r.deferred, d, n];
    };
}

// is use node n what a call calls (and not a function taken as a value)?
export func effect_is_call[n: i64] return[bool] {
    return (node_flags[n] & F_CALLEE) != 0;
}

// the function about to be checked has an effect[...] clause: it is held to
// it even when its body does nothing
export func effect_declares[] {
    record_now[];
}

/*
 * inside an @unsafe { } block the function's own effect[...] clause is
 * trusted, as its @profile is: the author vouches that what the block does
 * amounts to no more than the clause says.
 *
 * The block is needed only if something in it goes beyond the clause, which
 * is known once the sets are solved: G_vouches keeps what each block vouched
 * for, five words a time: the block, the record, what, whether `what` is a
 * declaration (1) or effect bits (0), and what a handler around it answers.
 */
mut G_vouches: i64 = 0;

func vouched_here[r: ptr[effect_record]] return[bool] {
    return gget_G_unsafe_depth[] != 0 && r.fn != 0 && node_kind[r.fn] != N_CLOSURE && effect_clause[r.fn] != 0;
}

func vouch[r: ptr[effect_record], what: i64, decl: i64] {
    set G_vouches = list_of[G_vouches];
    vec_push[G_vouches, cstr_at[gget_G_unsafe_block[]]];
    vec_push[G_vouches, cstr_at[vec_at[G_er_all, r.index]]];
    vec_push[G_vouches, cstr_at[what]];
    vec_push[G_vouches, cstr_at[decl]];
    vec_push[G_vouches, cstr_at[G_handled]];
}

export func effect_vouches[] return[i64] {
    return G_vouches;
}

// the code at n, being checked, has effects b
export func effect_note[b: i64, n: i64] {
    expr r = as_effect_record[record_now[]];
    if[vouched_here[r]] {
        vouch[r, b, 0];
        return;
    };
    if[(b & (0 -% 1 -% r.local)) == 0] {
        return;
    };
    set r.local = r.local | b;
    set r.where = list_of[r.where];
    vec_push[r.where, cstr_at[b]];
    vec_push[r.where, cstr_at[n]];
}

// the code at n, being checked, names function or op d: calls it, or makes
// a value that can
export func effect_uses[d: i64, n: i64] {
    if[d == 0 || (node_kind[d] != N_FUNC && node_kind[d] != N_OPDECL) || (node_flags[d] & F_PURE) != 0] {
        return;
    };
    if[func_body[d] == 0 && (node_flags[d] & (F_EFFECT | F_FOREIGN)) == 0] {
        // an interface names every effect its functions have
        return;
    };
    expr r = as_effect_record[record_now[]];
    if[vouched_here[r]] {
        vouch[r, d, 1];
        set r.vouched = list_of[r.vouched];
        edge_push[r.vouched, d, n];
        return;
    };
    if[gget_G_defer[] > 0] {
        set r.deferred = list_of[r.deferred];
        deferred_push[r.deferred, d, n];
    };
    expr s = node_symbol[d];
    if[G_handled == 0 && sym_some[s] && (node_flags[n] & F_CALLEE) != 0] {
        // one plain call of d says it all. (A function's symbol has no use
        // for the safety pass's stamp; a negative one is never the pass's.)
        expr stamp = 0 -% 1 -% r.index;
        if[s.sf_gen == stamp] {
            return;
        };
        set s.sf_gen = stamp;
    };
    set r.calls = list_of[r.calls];
    edge_push[r.calls, d, n];
}

// the code at n names symbol s
export func effect_uses_symbol[s: i64, n: i64] {
    expr y = as_sym[s];
    if[y.kind == SK_FUNC || y.kind == SK_OP] {
        effect_uses[y.decl, n];
    } elif[y.kind == SK_GLOBAL && (y.flags & SF_MUT) != 0] {
        effect_note[EF_STATE, n];
    };
}

// a pointer to store sd is made at n: when sd implements an interface, the
// pointer converts to a value whose table holds sd's ops
export func effect_uses_store[sd: i64, n: i64] {
    mut m: i64 = store_members[sd];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            effect_uses[m, n];
        };
        set m = node_next[m];
    };
}

// a ptr[store sd] becomes an interface value in the code being checked
export func effect_iface_value[sd: i64] {
    effect_uses_store[sd, gget_G_fn[]];
}

// a closure literal: its environment may go on the heap (known once the
// safety pass has seen where it is passed)
export func effect_closure[n: i64] {
    expr r = as_effect_record[record_now[]];
    if[vouched_here[r]] {
        // its captures are known later: count the block as needed
        unsafe_block_used[];
        return;
    };
    set r.calls = list_of[r.calls];
    edge_push[r.calls, n, n];
}

func word_byte[c: i64] return[bool] {
    return (c >= 'a' as i64 && c <= 'z' as i64) || (c >= 'A' as i64 && c <= 'Z' as i64) || (c >= '0' as i64 && c <= '9' as i64) || c == '_' as i64;
}

// a word of raw code that leaves it: a call, an indirect jump, a trap into
// the kernel, or nested assembly
func raw_word_leaves[w: str] return[bool] {
    return match w {
        "call" => true,
        "syscall" => true,
        "asm" => true,
        "sysenter" => true,
        "int" => true,
        "svc" => true,
        "swi" => true,
        "ecall" => true,
        "bl" => true,
        "blr" => true,
        "blx" => true,
        "br" => true,
        "jmp" => true,
        "jal" => true,
        "jalr" => true,
        "jr" => true,
        "tail" => true,
        _ => false,
    };
}

/*
 * can this raw body reach anything outside the program? Code that only
 * moves values, computes and touches memory cannot, so std's constants and
 * atomics need no clause. A directive (.inst, .byte) can spell any
 * instruction, so one counts; a local label (.L1) does not.
 */
func raw_reaches_out[b: i64] return[bool] {
    expr p     = rawblock_raw[b];
    expr n     = rawblock_raw_len[b];
    mut i: i64 = 0;
    limit[i < n] {
        expr c = byte_at[p, i];
        if[c == '/' as i64 && i +% 1 < n && byte_at[p, i +% 1] == '/' as i64] {
            // a comment
            limit[i < n && byte_at[p, i] != 10][i +%= 1] {};
            continue;
        };
        if[!word_byte[c]] {
            set i +%= 1;
            continue;
        };
        mut j: i64 = i;
        limit[j < n && word_byte[byte_at[p, j]]][j +%= 1] {};
        mut lead: i64 = 0; // the byte before the word
        if[i > 0] {
            set lead = byte_at[p, i -% 1];
        };
        if[lead == '.' as i64 && c != 'L' as i64 && (i < 2 || !word_byte[byte_at[p, i -% 2]])] {
            return true;
        };
        // %call and @call are names, not instructions
        if[lead != '%' as i64 && lead != '@' as i64 && raw_word_leaves[str_of[p +% i, j -% i]]] {
            return true;
        };
        set i = j;
    };
    return false;
}

// the effects of using d (above), once its own unit is solved
export func effect_of_decl[d: i64] return[i64] {
    if[node_kind[d] == N_CLOSURE] {
        if[closure_captures[d] != 0 && (node_flags[d] & F_STACKENV) == 0 && closure_arm[d] == 0] {
            return EF_ALLOC;
        };
        return 0;
    };
    expr c = effect_clause[d];
    if[c != 0] {
        return effect_bits[effect_entries[c], node_src[d]];
    };
    if[(node_flags[d] & F_PURE) != 0] {
        return 0;
    };
    if[(node_flags[d] & F_FOREIGN) != 0] {
        return EF_FFI;
    };
    if[(node_flags[d] & F_RAWBODY) != 0] {
        expr text = raw_body[d];
        if[text != 0 && raw_reaches_out[text]] {
            return EF_RAW;
        };
        return 0;
    };
    expr r = effect_record_of[d];
    if[r == 0] {
        return 0;
    };
    return as_effect_record[r].solved;
}

// what using d brings in, a closure's own effects included
export func effect_of_use[d: i64] return[i64] {
    if[node_kind[d] == N_CONSTRAINT] {
        // an operation of effect d, performed in a defer
        return effect_decl_bit[d];
    };
    if[node_kind[d] == N_CLOSURE] {
        expr r = effect_record_of[d];
        if[r != 0] {
            return as_effect_record[r].solved | effect_of_decl[d];
        };
    };
    return effect_of_decl[d];
}

// the set an interface writes on fn: 0 when it is empty or an importer can
// tell it from the declaration
export func effect_to_write[fn: i64] return[i64] {
    if[effect_clause[fn] != 0 || (node_flags[fn] & (F_PURE | F_FOREIGN)) != 0] {
        return 0;
    };
    return effect_of_decl[fn];
}

/*
 * the least set of every record: strongly connected components, callees
 * first. An edge under a handler passes on only what the handler does not
 * answer, so the members of a component can differ once it has such an edge;
 * without one they all have the same set.
 */
export func effects_solve[] {
    if[G_er_all == 0] {
        return;
    };
    // the graph goes when it is solved: only the records' sets stay
    fe_fn_begin[];
    solve_records[];
    fe_fn_end[];
}

// effect_of_decl, which may note a declared effect for the first time
func effect_of_decl_kept[d: i64] return[i64] {
    fe_perm_begin[];
    expr b = effect_of_decl[d];
    fe_perm_end[];
    return b;
}

func solve_records[] {
    expr n     = vec_len[G_er_all];
    expr adj   = fe_alloc[(n +% 1) *% 8];
    expr mask  = fe_alloc[(n +% 1) *% 8]; // 1: the record has an edge under a handler
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr r       = as_effect_record[vec_at[G_er_all, i]];
        set r.solved = r.local;
        mut es: i64  = 0;
        mut c: i64   = 0;
        limit[c < effect_list_len[r.calls]][c +%= 3] {
            expr d     = vec_at[r.calls, c];
            mut t: i64 = 0;
            if[node_kind[d] == N_CLOSURE] {
                set t        = effect_record_of[d];
                set r.solved = r.solved | effect_of_decl_kept[d];
            } elif[(node_flags[d] & (F_EFFECT | F_FOREIGN | F_RAWBODY)) == 0] {
                set t = effect_record_of[d];
            } else {
                set r.solved = r.solved | (effect_cover[effect_of_decl_kept[d]] & (0 -% 1 -% vec_at[r.calls, c +% 2]));
            };
            if[t != 0] {
                if[es == 0] {
                    set es = vec_new[];
                };
                vec_push[es, cstr_at[as_effect_record[t].index]];
                if[vec_at[r.calls, c +% 2] != 0] {
                    word_put[mask, i, 1];
                };
            };
        };
        word_put[adj, i, es];
    };
    expr comp = scc_of[n, adj];
    // the records by component: a component's callees have lower numbers
    expr first = fe_alloc[(n +% 1) *% 8];
    expr next  = fe_alloc[(n +% 1) *% 8];
    set i      = 0;
    limit[i < n][i +%= 1] {
        expr k = word_at[comp, i];
        word_put[next, i, word_at[first, k]];
        word_put[first, k, i +% 1];
    };
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        mut b: i64    = 0;
        mut some: i64 = 0;
        mut m: i64    = word_at[first, k];
        limit[m != 0] {
            set some = some | word_at[mask, m -% 1];
            set b    = b | as_effect_record[vec_at[G_er_all, m -% 1]].solved;
            expr es  = word_at[adj, m -% 1];
            if[es != 0] {
                mut j: i64 = 0;
                limit[j < vec_len[es]][j +%= 1] {
                    set b = b | as_effect_record[vec_at[G_er_all, vec_at[es, j]]].solved;
                };
            };
            set m = word_at[next, m -% 1];
        };
        if[some == 1] {
            solve_masked[word_at[first, k], next];
            continue;
        };
        set m = word_at[first, k];
        limit[m != 0] {
            set as_effect_record[vec_at[G_er_all, m -% 1]].solved = b;
            set m                                                 = word_at[next, m -% 1];
        };
    };
}

// a component with an edge under a handler: rounds until nothing is added
func solve_masked[first: i64, next: i64] {
    mut more = true;
    limit[more] {
        set more   = false;
        mut m: i64 = first;
        limit[m != 0] {
            fe_perm_begin[];
            expr r     = as_effect_record[vec_at[G_er_all, m -% 1]];
            mut b: i64 = r.solved;
            mut c: i64 = 0;
            limit[c < effect_list_len[r.calls]][c +%= 3] {
                set b = b | (effect_cover[effect_of_use[vec_at[r.calls, c]]] & (0 -% 1 -% vec_at[r.calls, c +% 2]));
            };
            fe_perm_end[];
            if[b != r.solved] {
                set r.solved = b;
                set more     = true;
            };
            set m = word_at[next, m -% 1];
        };
    };
}

export func effect_records[] return[i64] {
    return G_er_all;
}

export func effects_begin[] {
    set G_vouches = 0;
    set G_er_all  = 0;
    set G_er_last = 0;
    set G_er_tab  = 0;
    set G_er_cap  = 0;
    set G_handled = 0;
    set G_er_fn   = 0;
    effects_reset[];
}
