// A literal has to fit its type above 64 bits as well (book 7.3): this is 2^64.
// expect-error: S005
func main[] {
    expr n: i65 = 18446744073709551616;
}
