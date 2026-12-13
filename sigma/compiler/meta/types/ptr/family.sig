// meta/types/ptr/family — the ptr family: pointers (book 1.1, ch. 5).
//
// ptr[T][N], own ptr, rawptr and voidptr.

use[MF_PTR, TY_PTR, TY_RAWPTR from defs];

export func ptr_family_of[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_PTR || k == TY_RAWPTR] {
            return MF_PTR;
        };
        return 0;
    };
}
