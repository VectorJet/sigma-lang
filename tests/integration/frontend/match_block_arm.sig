// A block arm of a match used as a value is S006: blocks are statements
// (book 10.9.2, 10.12), so the arm has no value to give.
// expect-error: S006
store[enum] v { B[bool]; I[i64]; }
func f[x: v] return[i64] {
    return match x {
        B[b] => { expr t = 7; t + 1 },
        I[n] => n,
    };
}
func main[] {
}
