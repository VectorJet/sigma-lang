// SIGMA.toml beside this file: pedantic warns but missing-docs is allowed,
// print-pair is denied (an error), eight parameters are allowed, and
// peek is on the public unsafe list (gone, also listed, is reported:
// this file has no such function).
// nit-args:
// expect: N016 1
// expect: N006 15
// expect: N012 19
// expect: N034 36
// expect-exit: 1
use[std::io];

func many[a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64] {
    io::out[a + b + c + d + e + f + g + h];
    io::print["\n"];
}

func spin[] {
    limit {
        io::out[1];
    };
}

// unsafe: reads the address it is given
public @unsafe func peek[p: i64] return[i64] {
    return p;
}

func main[] return[i64] {
    many[1, 2, 3, 4, 5, 6, 7, 8];
    return 0;
}

func guarded[ready: bool] return[i64] {
    mut value: i64 = 0;
    if[ready] {
        set value = 1;
    } else {
        return 0;
    };
    return value;
}
