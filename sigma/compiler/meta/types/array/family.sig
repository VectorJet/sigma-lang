/*
 * meta/types/array/family — the array family: fixed-size collections (book 1.7).
 *
 * array[T, D...] and tuple[T1, T2, ...]. The tuple is the heterogeneous member, so
 * it is an array but not a container (a container is uniform).
 */

use[MF_ARRAY, TY_ARRAY, TY_TUPLE from defs];

export func array_family_of[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_ARRAY || k == TY_TUPLE] {
            return MF_ARRAY;
        };
        return 0;
    };
}
