// The first 32 frames are kept, the origin among them; the rest are counted.
// expect-stderr:    = trace: tests/diag/zork-runtime/trace_deep.sig:9:19
// expect-stderr:             tests/diag/zork-runtime/trace_deep.sig:11:25  (x31)
// expect-stderr:             ... and 9 more
// expect-exit: 1
errset Deep { Bottom; }
func down[n: i64] return[i64!Deep] {
    if[n == 0] {
        return Err[Deep.Bottom];
    };
    expr v = down[n - 1]?;
    return Ok[v];
}
func main[] return[i64!Deep] {
    expr v = down[39]?;
    return Ok[v];
}
