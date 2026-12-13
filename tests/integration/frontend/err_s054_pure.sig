// A pure function cannot perform I/O (book 17.9.1, S054).
// expect-error: S054
use[std::io];
pure func loud[x: i64] return[i64] {
    io::out[x];
    return x;
}
func main[] {
}
