// A generator called from injected code: the note follows the chain back to
// the source that started it.
// expect-error: S004
// expect-diag: injected by generator 'twice' at
// expect-diag: via generator 'make_fn' at
@comptime func twice[x] return[expr] {
    return @ast { x * 2 };
}
@comptime func make_fn[] return[expr] {
    return @ast {
        func f[] return[i64] { return twice["a"]; }
    };
}
@comptime {
    make_fn[];
};
func main[] {
}
