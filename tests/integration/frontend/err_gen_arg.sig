// A generator called inside a generator is checked like a call (S007).
// expect-error: S007
@comptime func one[s: str] return[expr] {
    return @ast { 1 };
}
@comptime func G[] return[expr] {
    expr a = one[3];
    return @ast {};
}
@comptime {
    G[];
};
func main[] {
}
