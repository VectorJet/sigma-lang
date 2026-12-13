// An errset Err that reaches main: its variant name, exit 1 (book 23.8).
// expect-stderr: [Zork][Runtime] error: CoreError.NotFound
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
