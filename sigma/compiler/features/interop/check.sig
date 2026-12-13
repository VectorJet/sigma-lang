// features/interop/check — foreign signatures must use C-mappable types.

use[
    TY_BOOL,
    TY_CHAR,
    TY_CSTR,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FUNC,
    TY_INT,
    TY_PTR,
    TY_RAWPTR,
    TY_STORE,
    TY_STR,
    TY_UNION,
    TY_VOID,
    from defs
];
use[N_BIND, N_FUNC from syntax];
use[node_kind, node_next, node_symbol, node_ty from node];
use[as_sym, as_ty, ty_h from records];
use[zork_reason, zork_ref from sigma::zork::context];
use[ty_is_agg, ty_void from sigma::compiler::infrastructure::types::database];
use[msg_types, sem_err from sigma::compiler::infrastructure::sema::report];
use[sem_collect, sem_resolve from sigma::compiler::features::declarations::resolve];
use[bind_type from sigma::compiler::features::bindings::ast];
use[func_params from sigma::compiler::features::functions::ast];
use[foreign_decls from sigma::compiler::features::interop::ast];

// the functions of a foreign block in the declaration passes
export func foreign_pass[n: i64, which: i64] {
    mut d: i64 = foreign_decls[n];
    limit[d != 0] {
        if[node_kind[d] == N_FUNC] {
            if[which == 1] {
                sem_collect[d];
            } elif[which == 4] {
                sem_resolve[d];
                check_c_signature[d];
            };
        } elif[node_kind[d] == N_BIND] {
            // a global variable of the C library (book 26.4.3)
            if[which == 1] {
                sem_collect[d];
            } elif[which == 4] {
                sem_resolve[d];
                if[bind_type[d] == 0] {
                    zork_reason["foreign-global-type"];
                    sem_err["S006", d, "A foreign global needs a type"];
                } elif[c_mappable[ty_h[node_symbol[d].ty], 0] == 0] {
                    zork_ref["26.2"];
                    sem_err[
                        "S059",
                        d,
                        msg_types[
                            "Foreign global of type ",
                            ty_h[node_symbol[d].ty],
                            " has no C mapping",
                            ty_void[],
                            "",
                        ],
                    ];
                };
            };
        };
        set d = node_next[d];
    };
}

// a type that crosses the C boundary as the book's table maps it (26.2)
export func c_mappable[t: i64, is_ret: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_INT] {
            if[as_ty[t].a <= 64] {
                return 1;
            };
            return 0;
        };
        if[k == TY_BOOL || k == TY_CHAR || k == TY_F32 || k == TY_F64 || k == TY_PTR || k == TY_RAWPTR || k == TY_CSTR || k == TY_FUNC || k == TY_ERROR] {
            return 1;
        };
        if[k == TY_VOID && is_ret == 1] {
            return 1;
        };
        if[k == TY_STR && is_ret == 0] {
            // { data, len }: two words in registers on every target ABI
            return 1;
        };
        if[k == TY_UNION && ty_is_agg[t] == 0] {
            // payloadless nominal enums cross the boundary as their backing
            // integer, not as a tagged aggregate (book 26.2, 26.4.3)
            return 1;
        };
        if[k == TY_STORE || k == TY_UNION] {
            // a C struct by value (book 26.4, 26.5): the target ABI's rules
            return 1;
        };
        return 0;
    };
}

// S059: a foreign signature must use C-mappable types
export func check_c_signature[fn: i64] {
    mut p: i64 = func_params[fn];
    limit[p != 0] {
        expr pt = node_ty[p];
        if[pt != 0 && c_mappable[pt, 0] == 0] {
            zork_ref["26.2"];
            sem_err[
                "S059",
                p,
                msg_types["Foreign C parameter of type ", pt, " has no C mapping", ty_void[], ""],
            ];
        };
        set p = node_next[p];
    };
    expr rt = node_ty[fn];
    if[rt != 0 && c_mappable[rt, 1] == 0] {
        sem_err[
            "S059",
            fn,
            msg_types["Foreign C return type ", rt, " has no C mapping here", ty_void[], ""],
        ];
    };
}
