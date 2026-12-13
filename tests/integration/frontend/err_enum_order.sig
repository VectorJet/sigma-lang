// Variants have identity, not an order: < on an enum is S004 (book 6.5).
// expect-error: S004
store[enum] Color { Red; Green; }
func main[] return[i64] {
    if[Color.Red < Color.Green] { return 1; };
    return 0;
}
