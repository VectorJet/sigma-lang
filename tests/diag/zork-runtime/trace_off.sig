// -Z zork-traces=off: no trace rows.
// flags: -Z zork-traces=off
// expect-stderr: [Zork][Runtime] error: Deep.Bottom
// expect-no-stderr: = trace:
// expect-exit: 1
errset Deep { Bottom; }
func down[] return[i64!Deep] {
    return Err[Deep.Bottom];
}
func main[] return[i64!Deep] {
    expr v = down[]?;
    return Ok[v];
}
