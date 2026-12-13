// meta/types/logical/family — the logical family (book 1.5).
//
// bool is the concrete member; it is not a number and not a bit or u1 (book 1.3.1).

use[MF_LOGICAL, TY_BOOL from defs];
use[as_ty from records];

export func logical_family_of[t: i64] return[i64] {
    if[as_ty[t].kind == TY_BOOL] {
        return MF_LOGICAL;
    };
    return 0;
}
