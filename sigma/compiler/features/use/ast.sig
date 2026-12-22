/*
 * features/use/ast — the N_USE node (book 18.5).
 *
 * The only place that knows where a use declaration keeps its parts. A node
 * is a 64-byte record (defs.sig NODE_SIZE); a use fills these fields:
 *
 *   NA  path    the module path, an N_IDENT list (a, b, c for a::b::c)
 *   NB  grant   the effects after `with` (type-path nodes; the word none alone
 *               grants nothing), or 0 for an unrestricted import
 *   NC  alias   the `as` name (an N_IDENT), or 0
 *   ND  items   the imported names (an N_IDENT list) for `use[x, y from m]`, or 0;
 *               an item's NC stores its local alias (also an N_IDENT), or 0
 *   NE  module  the module id + 1 once resolved (features/use/resolve), 0 before
 *   NF  header  for a C header use, the header file name as a C string
 *   NFLAGS      F_FOREIGN: the module is made from a C header; F_EXPORT: re-exported
 *
 * Everything else about the node (kind, next sibling, source, position) is
 * the generic node header that every feature shares.
 */

use[F_EXPORT, F_FOREIGN from defs];
use[N_USE from syntax];
use[cstr_at from rt];
use[
    node_a,
    node_b,
    node_c,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    from node
];

export func use_path[n: i64] return[i64] {
    return node_a[n];
}

export func use_set_path[n: i64, path: i64] {
    node_set_a[n, cstr_at[path]];
}

export func use_grant[n: i64] return[i64] {
    return node_b[n];
}

export func use_set_grant[n: i64, l: i64] {
    node_set_b[n, cstr_at[l]];
}

export func use_alias[n: i64] return[i64] {
    return node_c[n];
}

export func use_set_alias[n: i64, alias: i64] {
    node_set_c[n, alias];
}

export func use_items[n: i64] return[i64] {
    return node_d[n];
}

export func use_set_items[n: i64, items: i64] {
    node_set_d[n, items];
}

// the local name of one selected item, or 0 when it keeps its source name
export func use_item_alias[item: i64] return[i64] {
    return node_c[item];
}

export func use_set_item_alias[item: i64, alias: i64] {
    node_set_c[item, alias];
}

// the module id + 1 the use resolved to; 0 when unresolved
export func use_module[n: i64] return[i64] {
    return node_e[n];
}

export func use_set_module[n: i64, mid1: i64] {
    node_set_e[n, mid1];
}

// the header file name (C string) of a header use
export func use_header[n: i64] return[i64] {
    return node_f[n];
}

export func use_set_header[n: i64, name: i64] {
    node_set_f[n, name];
}

// 1 for a use of a C header (`use "x.h"`, `use[c::x]`)
export func use_is_header[n: i64] return[i64] {
    if[(node_flags[n] & F_FOREIGN) != 0] {
        return 1;
    };
    return 0;
}

export func use_mark_header[n: i64] {
    node_set_flags[n, node_flags[n] | F_FOREIGN];
}

// 1 for `export use[...]`, which re-exports what it imports
export func use_is_export[n: i64] return[i64] {
    if[(node_flags[n] & F_EXPORT) != 0] {
        return 1;
    };
    return 0;
}

// 1 when n is a use declaration
export func use_is[n: i64] return[i64] {
    @unsafe {
        if[deref[bitcast[n, rawptr], i64] == N_USE] {
            return 1;
        };
        return 0;
    };
}

// N_MODE: a/b name
export func mode_name[n: i64] return[i64] {
    return node_a[n];
}

export func mode_name_len[n: i64] return[i64] {
    return node_b[n];
}
