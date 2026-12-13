// @comptime on[...] listens for store, func or done (book 22.16, S110).
// expect-error: S110
@comptime func g[] return[expr] {
    return @ast { };
}
@comptime on[parsed] g;
func main[] {
}
