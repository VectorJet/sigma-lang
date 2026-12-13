// meta/types/aggregate/structype/family — stores with fields only (book 1.7).

// a store that declares no operations; complex is numeric and is classified first

use[MF_STRUCTYPE, TY_STORE from defs];
use[as_ty from records];
use[store_has_ops from sigma::compiler::meta::types::aggregate::optype::family];

export func structype_family_of[t: i64] return[i64] {
    if[as_ty[t].kind == TY_STORE && store_has_ops[t] == 0] {
        return MF_STRUCTYPE;
    };
    return 0;
}
