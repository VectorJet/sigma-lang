// A report inside what derive[G] injected names the derive.
// expect-error: S006
// expect-diag: injected by derive 'Describe' at
@comptime func Describe[T] return[expr] {
    return @ast {
        func describe[obj: T] return[str] { return obj.age * 2; }
    };
}
derive[Describe]
store person {
    age: i64;
}
func main[] {
}
