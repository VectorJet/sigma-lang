// several errors about one name: -Z zork-prose explains each as a paragraph,
// and the closing box says what they share (tests/harness/toolchain: prose)
func fill[s: mut slice[i64], n: i64] {
    set s[0] = n;
}

func main[] return[i64] {
    expr buf = 1;
    set buf = 2;
    set buf = 3;
    expr y: str = buf;
    set buf = 4;
    return 0;
}
