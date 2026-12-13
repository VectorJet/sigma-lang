// A report inside an expression a generator spliced at a call names the call.
// expect-error: S004
// expect-diag: injected by generator 'twice' at
@comptime func twice[x] return[expr] {
    return @ast { x * 2 };
}
func main[] {
    expr s: str = twice["a"];
}
