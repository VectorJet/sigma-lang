// Handlers: `?`, return and continue in a handled body leave the function or
// loop as anywhere; large and float operands; a generic function.
// expect-out: s1 d0 d1 d2 err
// expect-out: s2 d0 d1 d2 err
// expect-out: s3 d0 d1 s4 d2 d3 err
// expect-out: s1030 d0 d1 d2 ok 1032
// expect-out: s1040 d0 d1 d2 ok 1043
// expect-out: 7
use[std::io];
store big { mut a: i64; mut b: array[i64, 6]; }
effect mk { op big_of[x: i64, y: f64] return[big]; op half[x: f64] return[f64]; abort op stop[b: big] return[f64]; }
effect[mk] func work[n: i64] return[f64] {
    expr b = mk.big_of[n, 1.5];
    if[n > 2] { return mk.stop[b]; };
    return mk.half[b.b[3] as f64] + 0.25;
}
effect[mk] func gen[T: type][x: T, n: i64] return[T] { expr y = work[n]; return x; }
func tryit[n: i64] return[i64!str] { if[n < 0] { return Err["neg"]; }; return Ok[n]; }
effect[mk] func mixed[n: i64] return[i64!str] { expr v = tryit[n]?; expr z = work[v]; return Ok[v + 1]; }
func outer[n: i64] return[i64!str] {
    // `?` and return inside a handle body leave the function
    mut seen: i64 = 0;
    over[i = 0 to 3] {
        defer io::print["d", i, " "];
        handle {
            if[i == 1] { continue; };
            expr m = mixed[n - i]?;
            set seen += m;
            if[seen > 100] { return Ok[seen]; };
        } with {
            mk.big_of[x, y] => { mut r: big; set r.a = x; set r.b[3] = x * 10; resume r; },
            mk.half[x] => { resume x / 2.0; },
            mk.stop[b] => { set seen += b.b[3] + 1000; },
        };
        io::print["s", seen, " "];
    };
    return Ok[seen];
}
func main[] {
    over[n = 0 to 4] {
        match outer[n] { Ok[v] => { io::print["ok ", v, "\n"]; }, Err[e] => { io::print["err\n"]; }, };
    };
    expr g = handle { gen[i64][5, 1] + gen[i64][6, 7] } with {
        mk.big_of[x, y] => { mut r: big; set r.a = x; set r.b[3] = 4; resume r; },
        mk.half[x] => { resume x; },
        mk.stop[b] => { b.a },
    };
    io::print[g, "\n"];
}
