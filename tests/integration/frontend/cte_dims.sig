// Compile-time execution sizes arrays (book 21.2): a pure call, a const
// computed by one, and a comptime block, in global and local arrays.
// expect-out: 16 6 120 4
use[std::io];
func square[x: i64] return[i64] {
    return x * x;
}
const N: i64 = square[2] + 2;
mut table: array[i64, square[4]];
func fact[n: i64] return[i64] {
    if[n <= 1] {
        return 1;
    };
    return n * fact[n - 1];
}
func main[] {
    mut local: array[i64, N];
    mut wide: array[u8, fact[5]];
    mut small: array[i64, @comptime { return 2 + 2; }];
    io::print[len[table], " ", len[local], " ", len[wide], " ", len[small], "\n"];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
