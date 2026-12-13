// meta/types/aggregate/optype/family — stores that declare operations (book 1.7).

// does a store declare operations (optype) or fields only (structype)?

use[MF_OPTYPE, TY_STORE from defs];
use[N_FUNC, N_OPDECL from syntax];
use[node_c, node_kind, node_next from node];
use[as_ty from records];

export func store_has_ops[t: i64] return[i64] {
    expr d = as_ty[t].c;
    if[d == 0] {
        return 0;
    };
    mut m: i64 = node_c[d];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC] {
            return 1;
        };
        set m = node_next[m];
    };
    return 0;
}

// a store that declares operations (its ops bring the callable category, book 1.8)
export func optype_family_of[t: i64] return[i64] {
    if[as_ty[t].kind == TY_STORE && store_has_ops[t] == 1] {
        return MF_OPTYPE;
    };
    return 0;
}
