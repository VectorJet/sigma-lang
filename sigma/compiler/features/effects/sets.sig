/*
 * features/effects/sets — effect sets as bits (book 17.9.4).
 *
 * The words the compiler knows take fixed bits; an effect a module declares
 * takes the next free one the first time the unit names it. A granted or
 * declared set covers what its effects include (`net` covers `io`).
 */

use[F_ABORT, F_EFFECT, F_PATH, NODE_SIZE, SK_IFACE, SK_NS from defs];
use[N_CONSTRAINT, N_IDENT, N_MEMBER, N_OPDECL from syntax];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    cstr_addr,
    cstr_at,
    cstr_eq,
    fe_alloc,
    fe_cstr_of,
    str_of,
    from rt
];
use[
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_set_flags,
    node_set_next,
    node_set_pos,
    node_set_src,
    node_src,
    from node
];
use[as_sym, sym_h, sym_some, symbol from records];
use[vec_at, vec_len, vec_new, vec_push from util];
use[zork_ref, zork_symbol, zork_what from sigma::zork::context];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[global_find_mod, module_export from sigma::compiler::infrastructure::types::scope];
use[
    sema_module_count,
    sema_module_prefixed,
    sema_module_sym,
    from sigma::compiler::infrastructure::sema::modules
];
use[
    store_members,
    store_name,
    store_name_len,
    store_set_members,
    store_set_name,
    store_set_name_len,
    from sigma::compiler::features::declarations::ast
];
use[effect_entry_shape, effect_includes, effect_is_decl from sigma::compiler::features::effects::ast];
use[
    ident_name,
    ident_name_len,
    member_name,
    member_name_len,
    member_object,
    from sigma::compiler::features::expressions::ast
];
use[buf_int from rt];

public const EF_STATE: i64  = 1;  // reads or writes a mutable global
public const EF_IO: i64     = 2;  // reads or writes a stream it already has
public const EF_ALLOC: i64  = 4;  // takes memory from the system or the heap
public const EF_FFI: i64    = 8;  // calls a foreign function
public const EF_RAW: i64    = 16; // runs @asm / @sigil that declares nothing
public const EF_FS: i64     = 32;
public const EF_NET: i64    = 64;
public const EF_PROC: i64   = 128;
public const EF_ENV: i64    = 256;
public const EF_TIME: i64   = 512;
public const EF_THREAD: i64 = 1024;
public const EF_RANDOM: i64 = 2048;
const EF_USER0: i64         = 12; // the first bit a declared effect takes
const EF_MAX: i64           = 62;

mut G_ef_decls: i64 = 0; // vec of the effect declarations with a bit, in bit order

mut G_ef_ops: bool = false; // an effect with operations has a bit: the unit may use handlers

export func effects_have_ops[] return[bool] {
    return G_ef_ops;
}

export func effects_reset[] {
    set G_ef_ops   = false;
    set G_ef_decls = vec_new[];
    set G_ef_far   = 0;
}

// the bit of a word the compiler knows, 0 for `none`, or -1
export func effect_word[p: i64, n: i64] return[i64] {
    return match str_of[p, n] {
        "none" => 0,
        "state" => EF_STATE,
        "io" => EF_IO,
        "alloc" => EF_ALLOC,
        "ffi" => EF_FFI,
        "raw" => EF_RAW,
        "fs" => EF_FS,
        "net" => EF_NET,
        "proc" => EF_PROC,
        "env" => EF_ENV,
        "time" => EF_TIME,
        "thread" => EF_THREAD,
        "random" => EF_RANDOM,
        _ => 0 -% 1,
    };
}

func effect_word_name[k: i64] return[cstr] {
    return match k {
        0 => "state",
        1 => "io",
        2 => "alloc",
        3 => "ffi",
        4 => "raw",
        5 => "fs",
        6 => "net",
        7 => "proc",
        8 => "env",
        9 => "time",
        10 => "thread",
        _ => "random",
    };
}

// the bit of effect declaration d
export func effect_decl_bit[d: i64] return[i64] {
    if[G_ef_decls == 0] {
        effects_reset[];
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_ef_decls]][i +%= 1] {
        if[vec_at[G_ef_decls, i] == d] {
            return 1 << (EF_USER0 +% i);
        };
    };
    if[EF_USER0 +% i >= EF_MAX] {
        zork_ref["17.9.4"];
        sem_err["S125", d, "A program unit can name at most 50 declared effects"];
        return 0;
    };
    vec_push[G_ef_decls, cstr_at[d]];
    if[store_members[d] != 0] {
        set G_ef_ops = true;
    };
    return 1 << (EF_USER0 +% i);
}

// the declaration behind bit number k, or 0 for a built-in word
export func effect_bit_decl[k: i64] return[i64] {
    if[k < EF_USER0 || G_ef_decls == 0 || k -% EF_USER0 >= vec_len[G_ef_decls]] {
        return 0;
    };
    return vec_at[G_ef_decls, k -% EF_USER0];
}

// the declaration an effect name in module m stands for, or 0
export func effect_decl_named[e: i64, m: i64] return[i64] {
    mut s: i64 = 0;
    if[node_kind[e] == N_IDENT] {
        set s = sym_h[global_find_mod[m, ident_name[e], ident_name_len[e]]];
    } elif[node_kind[e] == N_MEMBER && (node_flags[e] & F_PATH) != 0] {
        expr ns = effect_namespace[member_object[e], m];
        if[ns != 0] {
            set s = sym_h[module_export[as_sym[ns].aux, cstr_at[member_name[e]], member_name_len[e]]];
        };
    };
    if[s == 0 || as_sym[s].kind != SK_IFACE || !effect_is_decl[as_sym[s].decl]] {
        return 0;
    };
    return as_sym[s].decl;
}

func effect_namespace[e: i64, m: i64] return[i64] {
    mut s: i64 = 0;
    if[node_kind[e] == N_IDENT] {
        set s = sym_h[global_find_mod[m, ident_name[e], ident_name_len[e]]];
    } elif[node_kind[e] == N_MEMBER] {
        expr outer = effect_namespace[member_object[e], m];
        if[outer != 0] {
            set s = sym_h[module_export[as_sym[outer].aux, cstr_at[member_name[e]], member_name_len[e]]];
        };
    };
    if[s == 0 || as_sym[s].kind != SK_NS] {
        return 0;
    };
    return s;
}

// is entry e the `_` that marks a set an interface inferred?
export func effect_is_inferred_mark[e: i64] return[bool] {
    return e != 0 && node_kind[e] == N_IDENT && ident_name_len[e] == 1 && str_of[ident_name[e], 1] == "_";
}

// the bits of an entry list, its names looked up in module m
export func effect_bits[list: i64, m: i64] return[i64] {
    mut b: i64 = 0;
    mut e: i64 = list;
    // an interface's inferred set names each declared effect by its module's
    // canonical path, which the importer may not have imported itself
    expr canon = effect_is_inferred_mark[e];
    if[canon] {
        set e = node_next[e];
    };
    limit[e != 0] {
        mut w: i64 = 0 -% 1;
        if[node_kind[e] == N_IDENT] {
            set w = effect_word[ident_name[e], ident_name_len[e]];
        };
        if[w >= 0] {
            set b = b | w;
        } elif[canon] {
            set b = b | effect_decl_bit[effect_decl_canonical[e]];
        } else {
            expr d = effect_decl_named[e, m];
            if[d != 0] {
                set b = b | effect_decl_bit[d];
            } else {
                effect_unknown[e];
            };
        };
        set e = node_next[e];
    };
    return b;
}

// the last component of path e, and the module before it as a.b.c into b
func effect_path_to[b: i64, e: i64] {
    if[node_kind[e] == N_IDENT] {
        buf_mem[b, ident_name[e], ident_name_len[e]];
        return;
    };
    effect_path_to[b, member_object[e]];
    buf_cstr[b, "."];
    buf_mem[b, member_name[e], member_name_len[e]];
}

mut G_ef_far: i64 = 0; // vec of [path, declaration] for effects of modules not loaded

/*
 * the declaration a canonical path names. When its module is not part of
 * this compile nothing here can grant it, but the effect must not be lost:
 * a declaration of its own, named by the path, stands for it.
 */
func effect_decl_canonical[e: i64] return[i64] {
    if[node_kind[e] == N_MEMBER] {
        expr b = buf_new[64];
        effect_path_to[b, member_object[e]];
        expr want  = cstr_at[buf_cstr_copy[b]];
        mut m: i64 = 0;
        limit[m < sema_module_count[]][m +%= 1] {
            if[cstr_eq[cstr_addr[sema_module_sym[m]], want] == 1] {
                expr s = global_find_mod[m, member_name[e], member_name_len[e]];
                if[sym_some[s] && s.kind == SK_IFACE && effect_is_decl[s.decl]] {
                    return s.decl;
                };
            };
        };
    };
    expr p = buf_new[64];
    effect_path_to[p, e];
    expr path = buf_cstr_copy[p];
    if[G_ef_far == 0] {
        set G_ef_far = vec_new[];
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_ef_far]][i +%= 2] {
        if[cstr_eq[vec_at[G_ef_far, i], cstr_at[path]] == 1] {
            return vec_at[G_ef_far, i +% 1];
        };
    };
    expr d = fe_alloc[NODE_SIZE];
    @unsafe {
        set deref[bitcast[d, rawptr], i64] = N_CONSTRAINT;
    };
    node_set_flags[d, F_EFFECT];
    node_set_src[d, node_src[e]];
    node_set_pos[d, node_pos[e]];
    store_set_name[d, path];
    store_set_name_len[d, buf_len[p]];
    far_operations[d, effect_entry_shape[e]];
    vec_push[G_ef_far, cstr_at[path]];
    vec_push[G_ef_far, cstr_at[d]];
    return d;
}

// operations for a stand-in declaration: as many as the real one has, and
// one that aborts if it has one (see effect_shape)
func far_operations[d: i64, shape: i64] {
    mut k: i64 = shape / 2;
    limit[k > 0][k -%= 1] {
        expr m = fe_alloc[NODE_SIZE];
        @unsafe {
            set deref[bitcast[m, rawptr], i64] = N_OPDECL;
        };
        if[k == 1 && shape % 2 == 1] {
            node_set_flags[m, F_ABORT];
        };
        node_set_next[m, store_members[d]];
        store_set_members[d, m];
    };
}

// what a caller must know of an effect to hand its handler on: the number of
// its operations, doubled, plus 1 when one is an `abort op`
func effect_shape[d: i64] return[i64] {
    mut n: i64 = effect_can_abort[d] as i64;
    mut m: i64 = store_members[d];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            set n +%= 2;
        };
        set m = node_next[m];
    };
    return n;
}

func effect_unknown[e: i64] {
    mut p: i64 = 0;
    mut n: i64 = 0;
    if[node_kind[e] == N_IDENT] {
        set p = ident_name[e];
        set n = ident_name_len[e];
    } else {
        set p = member_name[e];
        set n = member_name_len[e];
    };
    zork_symbol[cstr_at[p], n];
    zork_what["effect"];
    zork_ref["17.9.4"];
    sem_err["C020", e, msg_name["Undefined effect '", p, n, "'"]];
}

// b with everything its effects include
export func effect_cover[b: i64] return[i64] {
    mut c: i64 = b;
    if[(b & (EF_FS | EF_NET | EF_PROC)) != 0] {
        set c = c | EF_IO;
    };
    mut k: i64 = EF_USER0;
    limit[(c >> k) != 0][k +%= 1] {
        // an included effect may take a later bit, or an earlier one: add
        // the whole closure of each
        if[((b >> k) & 1) != 0] {
            expr d = effect_bit_decl[k];
            if[d != 0 && effect_includes[d] != 0] {
                expr inc = effect_bits[effect_includes[d], node_src[d]];
                if[(inc & (0 -% 1 -% c)) != 0] {
                    set c = c | effect_cover[inc | c];
                };
            };
        };
    };
    return c;
}

// has the effect of bit number k operations (so it needs a handler)?
export func effect_bit_has_ops[k: i64] return[bool] {
    expr d = effect_bit_decl[k];
    return d != 0 && store_members[d] != 0;
}

// the bits of b whose effects have operations
export func effect_op_bits[b: i64] return[i64] {
    mut r: i64 = 0;
    mut k: i64 = EF_USER0;
    limit[(b >> k) != 0][k +%= 1] {
        if[((b >> k) & 1) != 0 && effect_bit_has_ops[k]] {
            set r = r | (1 << k);
        };
    };
    return r;
}

// the bits of b whose effects have an `abort op`
export func effect_abort_bits[b: i64] return[i64] {
    mut r: i64 = 0;
    mut k: i64 = EF_USER0;
    limit[(b >> k) != 0][k +%= 1] {
        if[((b >> k) & 1) != 0 && effect_bit_decl[k] != 0 && effect_can_abort[effect_bit_decl[k]]] {
            set r = r | (1 << k);
        };
    };
    return r;
}

export func effect_can_abort[d: i64] return[bool] {
    mut m: i64 = store_members[d];
    limit[m != 0] {
        if[(node_flags[m] & F_ABORT) != 0] {
            return true;
        };
        set m = node_next[m];
    };
    return false;
}

// append the names in b to buffer m, separated by ", "
export func effect_names_to[m: i64, b: i64] {
    mut first: i64 = 1;
    mut k: i64     = 0;
    limit[k < EF_MAX][k +%= 1] {
        if[((b >> k) & 1) != 0] {
            if[first == 0] {
                buf_cstr[m, ", "];
            };
            set first = 0;
            expr d    = effect_bit_decl[k];
            if[d != 0] {
                buf_mem[m, store_name[d], store_name_len[d]];
            } else {
                buf_cstr[m, effect_word_name[k]];
            };
        };
    };
    if[first == 1] {
        buf_cstr[m, "none"];
    };
}

// b as an interface writes it: words, and canonical paths
export func effect_canon_to[m: i64, b: i64] {
    mut k: i64 = 0;
    limit[k < EF_MAX][k +%= 1] {
        if[((b >> k) & 1) == 0] {
            continue;
        };
        buf_cstr[m, ", "];
        expr d = effect_bit_decl[k];
        if[d == 0] {
            buf_cstr[m, effect_word_name[k]];
            continue;
        };
        if[sema_module_prefixed[node_src[d]] == 1 && global_find_mod[node_src[d], store_name[d], store_name_len[d]].decl == d] {
            path_colons[m, sema_module_sym[node_src[d]]];
            buf_cstr[m, "::"];
            buf_mem[m, store_name[d], store_name_len[d]];
        } else {
            // a far effect's name is its path already
            path_colons[m, cstr_at[fe_cstr_of[store_name[d], store_name_len[d]]]];
        };
        if[effect_shape[d] != 0] {
            buf_cstr[m, " "];
            buf_int[m, effect_shape[d]];
        };
    };
}

func path_colons[m: i64, t: cstr] {
    expr p     = cstr_addr[t];
    mut i: i64 = 0;
    limit[byte_at[p, i] != 0][i +%= 1] {
        if[byte_at[p, i] == '.' as i64] {
            buf_cstr[m, "::"];
        } else {
            buf_byte[m, byte_at[p, i]];
        };
    };
}

export func effect_set_text[b: i64] return[cstr] {
    expr m = buf_new[64];
    effect_names_to[m, b];
    return cstr_at[buf_cstr_copy[m]];
}
