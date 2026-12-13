// The compile-time keyword is @comptime (book 22.1): the old spelling is
// P038, and the token is still taken as the keyword (one error, no
// cascade).
// expect-error: P038
// expect-diag: Write @comptime
comptime func two[] return[i64] {
    return 2;
}
func main[] return[i64] {
    return two[];
}
