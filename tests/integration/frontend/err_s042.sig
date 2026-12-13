// A variant matched twice is S042.
// expect-error: S042
func f[u: i64 | str] return[i64] {
    return match u { i64 => 1, i64 => 2, str => 3 };
}
func main[] {}
