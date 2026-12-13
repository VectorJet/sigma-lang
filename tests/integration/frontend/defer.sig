// defer runs at scope exit in reverse order; errdefer only on error exits
// (book 23.7).
// expect-out: body a
// expect-out: d2 d1
// expect-out: loop 0 end;loop 1 1end;
// expect-out: ok
// expect-out: undo fail
use[std::io];
func two[] {
    defer io::out["d1\n"];
    defer io::out["d2 "];
    io::out["body a\n"];
}
func attempt[fail: bool] return[Result[i64, str]] {
    errdefer io::out["undo "];
    if[fail] {
        return Err["fail"];
    };
    return Ok[1];
}
func main[] {
    two[];
    mut i: i64 = 0;
    limit[i < 2][i += 1] {
        defer io::out[";"];
        io::print["loop ", i];
        defer io::out["end"];
        io::out[" "];
        if[i == 1] {
            defer io::out[i];
        };
    };
    io::out["\n"];
    expr r = attempt[false];
    match[r] {
        Ok[v] => { io::out["ok\n"]; },
        Err[m] => { io::out[m]; },
    };
    expr r2 = attempt[true];
    match[r2] {
        Ok[v] => { io::out["ok\n"]; },
        Err[m] => { io::print[m, "\n"]; },
    };
}
