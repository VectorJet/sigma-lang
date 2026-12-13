/*
 * std/core/order — min, max and clamp for every num type (libsig core;
 * freestanding). Each is generic over the `num` meta-type (book 1.2), so one
 * definition serves i64, u8, i32, f64 and the rest, one instance per type:
 *
 *   use[min, max, clamp from std::core::order];
 *   min[3, 9]                 // 3, i64
 *   clamp[x, 0, w]            // x: i32 -> i32
 *   max[0.5, nan]             // 0.5: NaN is ignored
 *
 * The module holds no float primitives, so targets without 64-bit float
 * lowering (arm32/GBA) can import it.
 */

mode[functional];

// min, max and clamp for every num type (book 1.2): one instance per type.
// NaN-ignoring: the other operand wins when one is NaN.

// is x a NaN? Folded per instance: integer instances are just `false`
func is_nan[T: num][x: T] return[bool] {
    if[T == float] {
        // nit:ignore[identical-operands] only a NaN differs from itself
        return x != x;
    };
    return false;
}

func min[T: num][a: T, b: T] return[T] {
    if[is_nan[a]] {
        return b;
    };
    if[is_nan[b]] {
        return a;
    };
    if[a < b] {
        return a;
    };
    return b;
}

func max[T: num][a: T, b: T] return[T] {
    if[is_nan[a]] {
        return b;
    };
    if[is_nan[b]] {
        return a;
    };
    if[a > b] {
        return a;
    };
    return b;
}

func clamp[T: num][x: T, lo: T, hi: T] return[T] {
    return min[max[x, lo], hi];
}
