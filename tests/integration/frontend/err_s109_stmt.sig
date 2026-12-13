// Declarations cannot be spliced among a function's statements (book
// 22.15.3, S109).
// expect-error: S109
@comptime func mk[] return[expr] {
    return @ast {
        func helper[] return[i64] { return 1; }
    };
}
func main[] {
    mk[];
}
