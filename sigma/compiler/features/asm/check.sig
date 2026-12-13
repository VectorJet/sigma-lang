// features/asm/check — the body of an @asm / @sigil function.

use[NA, NC from defs];
use[N_EXPRSTMT, N_FUNC, N_OPDECL, N_RAWBLOCK, N_STORE from syntax];
use[cstr_at, mem_eq from rt];
use[node_a, node_b, node_d, node_e, node_kind, node_next, node_set_next from node];
use[sema_module_count, sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[raw_arch_here from sigma::compiler::features::asm::lower];
use[func_body from sigma::compiler::features::functions::ast];

// the @sigil / @asm node of a `= @sigil { ... }` body, or 0
export func raw_body[fn: i64] return[i64] {
    expr b = func_body[fn];
    if[b == 0] {
        return 0;
    };
    expr st = node_a[b];
    if[st == 0 || node_next[st] != 0 || node_kind[st] != N_EXPRSTMT] {
        return 0;
    };
    if[node_kind[node_a[st]] == N_RAWBLOCK] {
        return node_a[st];
    };
    return 0;
}

export func other_arch_decl[d: i64] return[i64] {
    if[d == 0 || (node_kind[d] != N_FUNC && node_kind[d] != N_OPDECL) || node_e[d] == 0] {
        return 0;
    };
    expr st = node_a[node_e[d]];
    if[st == 0 || node_next[st] != 0 || node_kind[st] != N_EXPRSTMT || node_a[st] == 0 || node_kind[node_a[st]] != N_RAWBLOCK] {
        return 0;
    };
    expr arch = node_d[node_a[st]];
    if[arch == 0 || raw_arch_here[arch] == 1] {
        return 0;
    };
    return 1;
}

// a declaration whose body is @asm for this target
export func this_arch_decl[d: i64] return[i64] {
    if[d == 0 || (node_kind[d] != N_FUNC && node_kind[d] != N_OPDECL) || node_e[d] == 0] {
        return 0;
    };
    expr st = node_a[node_e[d]];
    if[st == 0 || node_next[st] != 0 || node_kind[st] != N_EXPRSTMT || node_a[st] == 0 || node_kind[node_a[st]] != N_RAWBLOCK] {
        return 0;
    };
    expr arch = node_d[node_a[st]];
    if[arch != 0 && raw_arch_here[arch] == 1] {
        return 1;
    };
    return 0;
}

// a function or op with a body for every target (not an arch-tagged @asm)
export func any_arch_decl[d: i64] return[i64] {
    if[d == 0 || (node_kind[d] != N_FUNC && node_kind[d] != N_OPDECL)] {
        return 0;
    };
    if[node_e[d] == 0 || other_arch_decl[d] == 1 || this_arch_decl[d] == 1] {
        return 0;
    };
    return 1;
}

// does the list starting at first hold an @asm declaration for this target
// of the same kind and name as d?
export func asm_here_named[first: i64, d: i64] return[i64] {
    mut it: i64 = first;
    limit[it != 0] {
        if[it != d && node_kind[it] == node_kind[d] && this_arch_decl[it] == 1 && node_b[it] == node_b[d] && mem_eq[node_a[it], node_b[it], cstr_at[node_a[d]], node_b[d]] == 1] {
            return 1;
        };
        set it = node_next[it];
    };
    return 0;
}

/*
 * the list at head without other targets' declarations. A declaration with
 * an ordinary body beside same-named @asm declarations is their fallback:
 * it stays only when none of them is for this target (book 18: a portable
 * body for targets the @asm variants do not cover).
 */
export func drop_other_arch_list[head: i64] {
    @unsafe {
        mut first: i64    = deref[bitcast[head, rawptr], i64];
        mut any_here: i64 = 0;
        mut sc: i64       = first;
        limit[sc != 0 && any_here == 0] {
            if[this_arch_decl[sc] == 1] {
                set any_here = 1;
            };
            set sc = node_next[sc];
        };
        mut prev: i64 = 0;
        mut it: i64   = first;
        limit[it != 0] {
            expr nx       = node_next[it];
            mut drop: i64 = other_arch_decl[it];
            if[drop == 0 && any_here == 1 && any_arch_decl[it] == 1 && asm_here_named[deref[bitcast[head, rawptr], i64], it] == 1] {
                set drop = 1;
            };
            if[drop == 1] {
                if[prev == 0] {
                    set deref[bitcast[head, rawptr], i64] = nx;
                } else {
                    node_set_next[prev, nx];
                };
            } else {
                if[node_kind[it] == N_STORE] {
                    drop_other_arch_list[it +% NC];
                };
                set prev = it;
            };
            set it = nx;
        };
    };
}

export func drop_other_arch[] {
    mut m: i64 = 0;
    limit[m < sema_module_count[]][m +%= 1] {
        drop_other_arch_list[sema_module_prog[m] +% NA];
    };
}
