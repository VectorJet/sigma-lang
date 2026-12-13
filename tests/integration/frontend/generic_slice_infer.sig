// T is inferred through slice[T] and mut slice[T] parameters (book 16.2),
// so numeric folds need no explicit type argument; std::core::order's
// min/max/clamp take one instance per num type, NaN-ignoring for floats.
// expect-out: 6 3.75 7 | 3 7 2.5 0.5 5 200
use[std::io];
use[clamp, max, min from std::core::order];
func total[T: num][s: slice[T]] return[T] {
    mut acc: T = 0;
    over[i = 0 until s.len] {
        set acc += s[i];
    };
    return acc;
}
func bump[T: num][s: mut slice[T]] return[T] {
    set s[0] += 1;
    return s[0];
}
func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    expr fs: array[f64, 2] = [1.5, 2.25];
    mut ys: array[i32, 2] = [6, 0];
    expr a: i32 = 3;
    expr b: i32 = 9;
    expr u: u8 = 200;
    expr w: u8 = 7;
    expr nan = 0.0 / 0.0;
    io::print[total[xs[..]], " ", total[fs[..]], " ", bump[ys[..]], " | "];
    io::print[min[a, b], " ", min[u, w], " ", min[2.5, 4.0], " ", max[nan, 0.5], " ", clamp[9, 0, 5], " ", max[u, w], "\n"];
}
