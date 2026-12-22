/*
 * features/use/lower — a use declaration in a module interface (.sigi).
 *
 * Separate compilation (book 18.12) writes a module's public surface as an
 * interface; its imports are recorded as canonical module names so a
 * dependent can be compiled against the interface alone. The module graph
 * has no machine code; this is where a use leaves the compiler.
 */

// a use, with canonical paths and explicit bindings
use[F_EXPORT, F_FOREIGN, SK_NS from defs];
use[buf_cstr, buf_data, buf_len, buf_mem, buf_new, cstr_addr from rt];
use[node_a, node_b, node_c, node_d, node_e, node_flags, node_next, node_src from node];
use[as_sym, sym_some from records];
use[use_grant, use_item_alias from sigma::compiler::features::use::ast];
use[global_find_mod from sigma::compiler::infrastructure::types::scope];
use[sema_module_sym from sigma::compiler::infrastructure::sema::modules];
use[effect_bits, effect_canon_to from sigma::compiler::features::effects::sets];
use[iface_item, iface_path from sigma::compiler::infrastructure::iface];

export func iface_use[b: i64, u: i64] {
    if[(node_flags[u] & F_FOREIGN) != 0] {
        iface_item[b, u, 0];
        return;
    };
    if[node_e[u] == 0] {
        // the builtin io namespace needs no import
        return;
    };
    mut ex: cstr = "";
    if[(node_flags[u] & F_EXPORT) != 0] {
        set ex = "export ";
    };
    expr target = node_e[u] -% 1;
    if[node_d[u] == 0] {
        mut nm: i64 = node_a[u];
        limit[node_next[nm] != 0] {
            set nm = node_next[nm];
        };
        if[node_c[u] != 0] {
            set nm = node_c[u];
        };
        buf_cstr[b, ex];
        buf_cstr[b, "use["];
        iface_path[b, cstr_addr[sema_module_sym[target]]];
        buf_cstr[b, " as "];
        buf_mem[b, node_a[nm], node_b[nm]];
        iface_grant[b, u];
        buf_cstr[b, "];\n"];
        return;
    };
    mut it: i64 = node_d[u];
    limit[it != 0] {
        mut bn: i64 = use_item_alias[it];
        if[bn == 0] {
            set bn = it;
            if[node_c[u] != 0] {
                set bn = node_c[u];
            };
        };
        // the binding resolved to a declaration or a namespace: name that
        expr s = global_find_mod[node_src[u], node_a[bn], node_b[bn]];
        if[sym_some[s] && s.kind == SK_NS] {
            buf_cstr[b, ex];
            buf_cstr[b, "use["];
            iface_path[b, cstr_addr[sema_module_sym[s.aux]]];
            buf_cstr[b, " as "];
            buf_mem[b, node_a[bn], node_b[bn]];
            iface_grant[b, u];
            buf_cstr[b, "];\n"];
        } elif[sym_some[s] && s.module != node_src[u]] {
            buf_cstr[b, ex];
            buf_cstr[b, "use["];
            buf_mem[b, s.name, s.len];
            buf_cstr[b, " from "];
            iface_path[b, cstr_addr[sema_module_sym[s.module]]];
            buf_cstr[b, " as "];
            buf_mem[b, node_a[bn], node_b[bn]];
            iface_grant[b, u];
            buf_cstr[b, "];\n"];
        };
        set it = node_next[it];
    };
}

// a use's `with`: it still holds for the bodies the interface carries, which
// other modules compile. Written as an inferred set is, by canonical path.
func iface_grant[b: i64, u: i64] {
    if[use_grant[u] == 0] {
        return;
    };
    expr es = buf_new[64];
    effect_canon_to[es, effect_bits[use_grant[u], node_src[u]]];
    if[buf_len[es] == 0] {
        buf_cstr[b, " with none"];
        return;
    };
    buf_cstr[b, " with _:"];
    buf_mem[b, buf_data[es] +% 1, buf_len[es] -% 1];
}
