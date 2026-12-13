// errdefer fires when ? propagates a failure but not on success; break
// runs the loop body's defers; a named result works in post (17.3).
// expect-out: [cleanup] e1
// expect-out: v=5
// expect-out: a;b;stop;
// expect-out: 16
use[std::io];
func parse_pos[x: i64] return[Result[i64, str]] {
    if[x < 0] {
        return Err["e1"];
    };
    return Ok[x];
}
func load[x: i64] return[Result[i64, str]] {
    errdefer io::out["[cleanup] "];
    expr v = parse_pos[x]?;
    return Ok[v];
}
post[out >= 0]
func sq[x: i64] return[out: i64] {
    return x * x;
}
func main[] {
    match[load[0 - 1]] {
        Ok[v] => { io::out["?\n"]; },
        Err[m] => { io::print[m, "\n"]; },
    };
    match[load[5]] {
        Ok[v] => { io::print["v=", v, "\n"]; },
        Err[m] => { io::out[m]; },
    };
    mut i: i64 = 0;
    limit[i < 5][i += 1] {
        defer io::out[";"];
        if[i == 2] {
            io::out["stop"];
            break;
        };
        if[i == 0] {
            io::out["a"];
        } else {
            io::out["b"];
        };
    };
    io::print["\n", sq[4], "\n"];
}
