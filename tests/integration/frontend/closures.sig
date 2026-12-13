// Closures (book 13.16): value and borrow captures, closures as values
// and parameters, closures returned from functions, zero-capture closure
// to func.
// expect-out: 15
// expect-out: 6
// expect-out: 3 4
// expect-out: 21
// expect-out: 8
use[std::io];
func apply[f: closure[i64] return[i64], x: i64] return[i64] {
    return f[x];
}
func adder[n: i64] return[closure[i64] return[i64]] {
    return closure[value[n]][x: i64] return[i64] {
        return x + n;
    };
}
func twice[f: func[i64] return[i64], x: i64] return[i64] {
    return f[f[x]];
}
func main[] {
    expr start = 10;
    expr add_base = closure[value[start]][x: i64] return[i64] {
        return x + start;
    };
    io::print[add_base[5], "\n"];
    mut count: i64 = 0;
    expr bump = closure[borrow[count]][by: i64] {
        set deref[addr[count]] += by;
    };
    bump[1];
    bump[5];
    io::print[count, "\n"];
    expr a3 = adder[3];
    expr a1 = adder[1];
    io::print[
        apply[a3, 0],
        " ",
        a1[a3[0]],
        "\n",
        apply[closure[value[start], value[a1]][x: i64] return[i64] { return a1[x] + start; }, 10],
        "\n",
    ];
    expr dbl = closure[][x: i64] return[i64] { return x * 2; } as func[i64] return[i64];
    io::print[twice[dbl, 2], "\n"];
}
