// A closure literal passed straight to a noescape parameter keeps its
// environment in the caller's frame (book 31.1.1): no heap block per call.
// Captures stay correct across loop iterations and recursion, and a closure
// given to an escaping parameter still gets a heap environment.
// expect-out: 4500001500000 120 42 7
use[std::io];

func apply[f: noescape closure[] return[i64]] return[i64] {
    return f[];
}

func apply2[f: noescape closure[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func keep[f: closure[] return[i64]] return[closure[] return[i64]] {
    return f;
}

// n! with each level's closure capturing that level's n
func fact[n: i64] return[i64] {
    if[n <= 1] {
        return 1;
    };
    return apply[closure[value[n]][] return[i64] { return n * fact[n - 1]; }];
}

func main[] {
    mut s: i64 = 0;
    over[i = 0 until 3000000] {
        set s += apply[closure[value[i]][] return[i64] { return i + 1; }];
    };
    expr base: i64 = 40;
    expr k: i64 = 7;
    expr kept = keep[closure[value[k]][] return[i64] { return k; }];
    expr added = apply2[closure[value[base]][x: i64] return[i64] { return base + x; }, 2];
    io::print[s, " ", fact[5], " ", added, " ", kept[], "\n"];
}
