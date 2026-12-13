// Result / T!E (book 23.4-23.6): Ok/Err, ?, catch default, catch arms,
// catch[e] { handler }, exhaustive match on Ok/Err.
// expect-out: ok 10
// expect-out: err
// expect-out: 20
// expect-out: -1
// expect-out: 99
// expect-out: handled 0
// expect-exit: 30
use[std::io];
errset MathError {
    DivByZero;
    Overflow;
}
func div[a: i64, b: i64] return[i64!MathError] {
    if[b == 0] {
        return Err[MathError.DivByZero];
    };
    return Ok[a / b];
}
func twice_div[a: i64, b: i64] return[i64!MathError] {
    expr q = div[a, b]?;
    return Ok[q * 2];
}
func main[] return[i64] {
    match div[20, 2] {
        Ok[v] => { io::print["ok ", v, "\n"]; },
        Err[e] => io::out["err\n"],
    };
    match twice_div[1, 0] {
        Ok[v] => io::out["ok\n"],
        Err[e] => io::out["err\n"],
    };
    expr t = twice_div[20, 2] catch[0];
    io::print[t, "\n"];
    expr d = div[5, 0] catch[MathError.DivByZero => -1, MathError.Overflow => -2];
    io::print[d, "\n"];
    expr h = div[99, 1] catch[e] { 0 };
    io::print[h, "\n"];
    expr z = div[1, 0] catch[e] {
        io::out["handled "];
        0
    };
    io::print[z, "\n"];
    return t + 10;
}
