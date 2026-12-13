/*
 * features/defer/lower — `defer` and `errdefer` in sigIL.
 *
 * A block registers its defers; leaving it (by fall-through, break, return or an
 * error exit) runs the pending ones at or above its depth, newest first.
 */

use[F_ERR from defs];
use[node_a, node_c, node_e, node_flags from node];
use[gen_stmt from sigma::compiler::core::hooks];
use[bind_snapshot, union_payload_ptr from sigma::compiler::features::unions::lower];

mut G_defers: i64 = 0; // pending defers: [statement, block depth] pairs
mut G_ndefer: i64 = 0;
mut G_oe_h: i64   = 0; // the error exit's Result (handle, type) for onerror
mut G_oe_t: i64   = 0;

// an error exit is about to run its defers with Result h of type t
export func set_onerror_value[h: i64, t: i64] {
    set G_oe_h = h;
    set G_oe_t = t;
}

// run the pending defers at depth >= min_depth, newest first; errdefers
// only on an error exit
export func run_defers[min_depth: i64, err: i64] {
    @unsafe {
        mut i: i64 = gget_G_ndefer[] -% 1;
        limit[i >= 0][i -%= 1] {
            if[deref[bitcast[gget_G_defers[] +% i *% 16 +% 8, rawptr], i64] >= min_depth] {
                gen_one_defer[deref[bitcast[gget_G_defers[] +% i *% 16, rawptr], i64], err];
            };
        };
    };
}

export func run_defers_from[start: i64, err: i64] {
    @unsafe {
        mut i: i64 = gget_G_ndefer[] -% 1;
        limit[i >= start][i -%= 1] {
            gen_one_defer[deref[bitcast[gget_G_defers[] +% i *% 16, rawptr], i64], err];
        };
    };
}

export func gen_one_defer[d: i64, err: i64] {
    if[(node_flags[d] & F_ERR) != 0 && err == 0] {
        return;
    };
    if[node_c[d] != 0] {
        // onerror[e] (book 23.7.3): e is the Err payload of the exit
        if[G_oe_h == 0 || node_e[node_c[d]] == 0] {
            return;
        };
        bind_snapshot[node_e[node_c[d]], union_payload_ptr[G_oe_h, G_oe_t]];
    };
    // the deferred statement must not run the defers again
    expr save = gget_G_ndefer[];
    gset_G_ndefer[0];
    gen_stmt[node_a[d]];
    gset_G_ndefer[save];
}

// shared state: reads of G_defers from other modules
export func gget_G_defers[] return[i64] {
    return G_defers;
}

export func gset_G_defers[v: i64] {
    set G_defers = v;
}

// shared state: reads of G_ndefer from other modules
export func gget_G_ndefer[] return[i64] {
    return G_ndefer;
}

export func gset_G_ndefer[v: i64] {
    set G_ndefer = v;
}
