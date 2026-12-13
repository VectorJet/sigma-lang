// meta/types/callable/closure/family — environment-bearing callables (book 1.8, ch. 13).
//
// closure[P...] return[R] is a fat { code, env } pair, structurally distinct from func.

use[MF_CLOSURE, TY_CLOSURE from defs];
use[as_ty from records];

export func closure_family_of[t: i64] return[i64] {
    if[as_ty[t].kind == TY_CLOSURE] {
        return MF_CLOSURE;
    };
    return 0;
}
