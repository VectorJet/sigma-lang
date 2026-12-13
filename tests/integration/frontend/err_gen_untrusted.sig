// Generated code is checked like handwritten code (book 22.9): a
// generated function returning a str from return[i64] is S006.
// expect-error: S006
@comptime {
    return @ast {
        func bad[] return[i64] { return "hello"; }
    };
};
func main[] {
}
