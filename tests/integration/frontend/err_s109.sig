// A generator's code must fit where it is spliced (book 22.15.3, S109):
// an expression generator called where declarations go.
// expect-error: S109
@comptime func two[] return[expr] {
    return @ast { 1 + 1 };
}
@comptime {
    two[];
};
func main[] {
}
