// A return trace (book 23.5.1): where the Err started, then each `?` that
// passed it on, out to main.
// expect-stderr: [Zork][Runtime] error: CoreError.NotFound
// expect-stderr:    = trace: tests/diag/zork-runtime/trace.sig:10:27
// expect-stderr:             tests/diag/zork-runtime/trace.sig:14:21
// expect-stderr:             tests/diag/zork-runtime/trace.sig:18:20
// expect-exit: 1
use[std::core::errors];
func load[n: i64] return[i64!errors::CoreError] {
    if[n > 2] { return Err[errors::CoreError.NotFound]; };
    return Ok[n];
}
func step[] return[i64!errors::CoreError] {
    expr v = load[5]?;
    return Ok[v];
}
func main[] return[i64!errors::CoreError] {
    expr v = step[]?;
    return Ok[v];
}
