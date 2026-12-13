// A report inside a declaration a generator injected names the generator and
// the call that injected it (infrastructure/context/inject).
// expect-error: S006
// expect-diag: injected by generator 'generate_getter' at
store user {
    name: str;
    age: i64;
}
@comptime func generate_getter[T][field: str] return[expr] {
    return @ast {
        func get_(field)[self: T] return[str] { return self.(field); }
    };
}
@comptime {
    generate_getter[user]["age"];
};
func main[] {
}
