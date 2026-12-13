// Continue targets the innermost loop's update point and unwinds iteration defers.
// expect-out: 1 3 5
// expect-out: 9
// expect-out: 3 6
// expect-out: ddxd
// expect-out: 0 2
use[std::io];

func main[] {
    limit[i = 0][i < 6][i += 1] {
        if[i % 2 == 0] {
            continue;
        };
        io::out[i];
        if[i != 5] {
            io::out[" "];
        };
    };
    io::out["\n"];

    mut total: i64 = 0;
    over[j = 0 to 5] {
        if[j % 2 == 0] {
            continue;
        };
        set total += j;
    };
    io::print[total, "\n"];

    mut outer: i64 = 0;
    mut inner: i64 = 0;
    over[i = 0 to 2] {
        set outer += 1;
        over[j = 0 to 2] {
            if[j == 1] {
                continue;
            };
            set inner += 1;
        };
    };
    io::print[outer, " ", inner, "\n"];

    limit[k = 0][k < 3][k += 1] {
        defer io::out["d"];
        if[k < 2] {
            continue;
        };
        io::out["x"];
    };
    io::out["\n"];

    over[k = 0 to 2] {
        match k {
            1 => continue,
            _ => io::out[k],
        };
        if[k != 2] {
            io::out[" "];
        };
    };
    io::out["\n"];
}
