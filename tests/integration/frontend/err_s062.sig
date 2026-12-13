// A generator must return one @ast expression (S062).
// expect-error: S062
@comptime func gen[a: i64] return[expr] {
    return a;
}
func main[] return[i64] {
    return gen[1];
}
