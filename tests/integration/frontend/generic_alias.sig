// Generic aliases expand at the use site (book 16.2.6), nest, and are seen
// through by type-argument inference.
// expect-exit: 15
type Box[T] = array[T, 1];
type Grid[T] = Box[Box[T]];
type Option[T] = T | null;
func first[T][b: Box[T]] return[T] {
    return b[0];
}
func get[f: bool] return[Option[i64]] {
    if[f] { return 5; };
    return null;
}
func main[] return[i64] {
    expr g: Grid[i64] = [[9]];
    expr b: Box[i64] = [6];
    mut r: i64 = g[0][0] + first[b];
    match get[false] {
        null => return r,
        _ => return 0,
    };
}
