// Compile-time execution (book ch. 21-22): pure calls in const
// initializers, recursion, comptime blocks with loops, comptime funcs,
// a local const, and the numeric intrinsics.
// expect-out: 16 3628800 1025 55 120 25
// expect-out: 8 127 -128 255 true false
// expect-out: 64 -9223372036854775808 18446744073709551615
use[std::io];
func square[x: i64] return[i64] {
    return x * x;
}
func fact[n: i64] return[i64] {
    if[n <= 1] {
        return 1;
    };
    return n * fact[n - 1];
}
@comptime func tri[n: i64] return[i64] {
    mut acc: i64 = 0;
    over[i = 1 to n] {
        set acc += i;
    };
    return acc;
}
@comptime func odd_sum[n: i64] return[i64] {
    mut acc: i64 = 0;
    over[i = 0 to n] {
        guard[i % 2 != 0] else {
            continue;
        };
        set acc += i;
    };
    return acc;
}
const S: i64 = square[4];
const F: i64 = fact[10];
@comptime {
    const W = (1 << 10) + 1;
}
const SUM: i64 = @comptime {
    mut acc: i64 = 0;
    limit[i = 1][i <= 10][i += 1] {
        set acc += i;
    };
    return acc;
};
func main[] {
    io::print[S, " ", F, " ", W, " ", SUM, " "];
    const T15: i64 = tri[15] - square[0];
    io::print[
        T15,
        " ",
        odd_sum[10],
        "\n",
        @widthOf[u8],
        " ",
        @maxVal[i8],
        " ",
        @minVal[i8],
        " ",
        @maxVal[u8],
        " ",
        @fits[u8][255],
        " ",
        @fits[i8][200],
        "\n",
        @widthOf[i64],
        " ",
        @minVal[i64],
        " ",
    ];
    expr big: u64 = @maxVal[u64];
    io::print[big, "\n"];
}
