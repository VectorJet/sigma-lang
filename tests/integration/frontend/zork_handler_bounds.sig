// Runtime checks reach the handler too (R001 here); a handler that
// returns still stops the program with the runtime code.
// expect-out: Array index out of bounds
// expect-exit: 1
use[std::io];
zork handler Report {
    op handle[self: Report, e: Error] {
        io::print[e.message[], "\n"];
    }
}
func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    mut i: i64 = 5;
    io::out[xs[i]];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
