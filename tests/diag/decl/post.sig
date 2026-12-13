// A postcondition in English: naming the result makes it post[...].
@decl "the result is positive"
func f[x: i64] return[i64] {
    return x - 10;
}
func main[] {
    f[std_arg[]];
}
func std_arg[] return[i64] { return 3; }
