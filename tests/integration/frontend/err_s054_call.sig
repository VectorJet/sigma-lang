// A readonly function may call only pure or readonly functions (S054).
// expect-error: S054
func plain[x: i64] return[i64] {
    return x;
}
readonly func wrap[x: i64] return[i64] {
    return plain[x];
}
func main[] {
}
