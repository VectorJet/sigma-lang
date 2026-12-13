// meta/types/union/family — the union family: sum types and nullability (book 1.8, ch. 12).
//
// T1 | T2 | ..., including T | null; optional is a label for a union with a null branch.

use[MF_UNION, TY_UNION from defs];
use[as_ty from records];

export func union_family_of[t: i64] return[i64] {
    if[as_ty[t].kind == TY_UNION] {
        return MF_UNION;
    };
    return 0;
}
