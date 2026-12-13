// An if arm of a match used as a value is S006 on that arm: if is a
// statement (book 10.7).
// expect-error: S006
store[enum] v { B[bool]; I[i64]; }
func f[x: v] return[i64] {
    return match x {
        B[b] => if[b] { 1 } else { 0 },
        I[n] => n,
    };
}
func main[] {
}
