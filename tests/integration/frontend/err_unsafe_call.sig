// Calling an unsafe function is itself an unsafe-boundary act: safe code
// needs an unsafe function or an @unsafe { } block around it (S006, book 5.15).
// expect-error: S006
@unsafe func raw_peek[p: noescape rawptr] return[i64] {
    return deref[p, i64];
}
func main[] {
    mut v: i64 = 1;
    expr x = raw_peek[addr[v] as rawptr];
}
