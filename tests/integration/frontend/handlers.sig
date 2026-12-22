// Handlers (book 17.9.5): operations reach their handler through calls; an
// abort runs the defers and errdefers of every function it leaves.
// expect-out: [lookup]
// expect-out: 208 1
// expect-out:   defer port
// expect-out:   got 30
// expect-out:   defer port
// expect-out:   defer twice
// expect-out: = 110 n=12
// expect-out:   defer port
// expect-out:   got 60
// expect-out:   errdefer port
// expect-out:   defer port
// expect-out:   defer twice
// expect-out: = -11 n=18
use[std::io];
effect config {
    op get[key: i64] return[i64];
    abort op missing[key: i64] return[i64];
}
effect log { op line[s: str]; }

func lookup[k: i64] return[i64] {
    log.line["lookup"];
    return config_get[k];
}
func config_get[k: i64] return[i64] { return reader.get[k] * 2; }
effect reader { op get[k: i64] return[i64]; }

effect[config, io] func port[k: i64] return[i64] {
    defer io::print["  defer port\n"];
    errdefer io::print["  errdefer port\n"];
    if[k > 9] { return config.missing[k] + 1; };
    return config.get[k];
}
effect[config, io] func twice[k: i64] return[i64] {
    defer io::print["  defer twice\n"];
    expr a = port[k];
    io::print["  got ", a, "\n"];
    return a + port[k + 5];
}
func main[] {
    mut n: i64 = 0;
    expr r: i64 = handle { lookup[4] } with {
        reader.get[k] => { set n += 1; resume k + 100; },
        log.line[s] => { io::print["[", s, "]\n"]; resume; },
    };
    io::print[r, " ", n, "\n"];
    over[i = 1 to 2] {
        expr v = handle { twice[i * 3] } with {
            config.get[k] => { set n += k; resume k * 10; },
            config.missing[k] => { 0 - k },
        };
        io::print["= ", v, " n=", n, "\n"];
    };
}
