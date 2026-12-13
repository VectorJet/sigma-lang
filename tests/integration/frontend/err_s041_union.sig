// A missing variant in a match on a union is S041.
// expect-error: S041
store[enum] Color { Red; Green; }
func f[c: Color] return[i64] {
    return match c { Red => 1 };
}
func main[] {}
