// Two uses of one block that bind the same name are ambiguous (book
// 18.5.7): D024, as at file level.
// expect-error: D024
store[enum] Color { Red; Green; }
store[enum] Light { Red; Amber; }
func main[] {
    use[Red from Color];
    use[Red from Light];
}
