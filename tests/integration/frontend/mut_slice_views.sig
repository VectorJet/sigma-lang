// mut slice[T]: from a mut array, written through, and read as slice[T].
// expect-out: 10
use[std::io];
func fill[s: mut slice[i64]] {
    over[i = 0 until s.len] { set s[i] = (i as i64) + 1; };
}
func sum[s: slice[i64]] return[i64] {
    mut t: i64 = 0;
    over[i = 0 until s.len] { set t += s[i]; };
    return t;
}
func main[] {
    mut a: array[i64, 4];
    fill[a[..]];
    io::print[sum[a[..]], "\n"];
}
