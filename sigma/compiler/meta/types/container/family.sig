/*
 * meta/types/container/family — the container family: uniform indexed storage (book 1.7).
 *
 * Plain array[T, D...] and every mathematical wrapper over it. A container has no
 * concrete type of its own: array and the mathematical types classify under their
 * own families, and the container bound admits both, so `T: container` indexes all.
 */

use[TY_ARRAY from defs];
use[as_ty from records];

export func container_admits[t: i64] return[i64] {
    if[as_ty[t].kind == TY_ARRAY] {
        return 1;
    };
    return 0;
}
