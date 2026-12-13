// The source of a variant use is an enum or an error set (book 18.5.7).
// expect-error: D039
const Color: i64 = 3;
func main[] {
    use[Red from Color];
}
