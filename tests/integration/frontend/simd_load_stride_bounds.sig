// The range pass knows i stays even here, but not that i + 4 fits: the
// load at i = 6 reaches past the array and traps R001 (book 2.2.3a).
// expect-exit: 1
use[std::io];
func main[] {
    expr a: array[i32, 8] = [1, 2, 3, 4, 5, 6, 7, 8];
    mut s: i32 = 0;
    limit[i = 2][i < 8][i += 4] {
        expr v = load[simd[i32, 4], a, i];
        set s = s + v[0];
    };
    io::print[s, " NOT REACHED\n"];
}
