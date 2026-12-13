// meta/types/num/family — the num family: int, float and complex (book 1.4).
//
// complex is the built-in store { re: f64; im: f64 }; it is numeric, not an aggregate.

// int, float, complex (and the untyped literals) belong to num; the
// absolute primitives byte and bit do not (book 1.3)

use[F_RAW, MF_NUM, TY_F32, TY_F64, TY_FLIT, TY_INT, TY_STORE, TY_ULIT from defs];
use[range_is from rt];
use[node_a, node_b, node_flags from node];
use[as_ty from records];

export func num_family_of[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_INT || k == TY_F32 || k == TY_F64 || k == TY_ULIT || k == TY_FLIT] {
            return MF_NUM;
        };
        if[k == TY_STORE && ty_is_complex[t] == 1] {
            return MF_NUM;
        };
        return 0;
    };
}

// complex (book 1.4, 5.x, 7.5): the built-in store { re: f64; im: f64 }
export func ty_is_complex[t: i64] return[i64] {
    if[t == 0 || as_ty[t].kind != TY_STORE || as_ty[t].c == 0] {
        return 0;
    };
    expr d = as_ty[t].c;
    if[range_is[node_a[d], node_b[d], "complex"] == 1 && (node_flags[d] & F_RAW) != 0] {
        return 1;
    };
    return 0;
}
