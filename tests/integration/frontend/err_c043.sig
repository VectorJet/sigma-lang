// A hook that contradicts the timeline's order is a cycle (C043).
// expect-error: C043
func late[] -> before[main] {
}
func main[] {
}
timeline {
    main[];
    late[];
}
