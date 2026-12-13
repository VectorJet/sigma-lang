// A block use of a variant the enum does not have is C020 (book 18.5.7).
// expect-error: C020
store[enum] Color { Red; Green; }
func main[] {
    use[Blue from Color];
}
