// meta/types/callable/func/family — thin function pointers (book 1.8, ch. 13).

use[MF_FUNC, TY_FUNC from defs];
use[as_ty from records];

export func func_family_of[t: i64] return[i64] {
    if[as_ty[t].kind == TY_FUNC] {
        return MF_FUNC;
    };
    return 0;
}
