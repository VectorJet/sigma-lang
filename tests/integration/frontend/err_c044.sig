// A hook that restates the timeline's order is C044.
// expect-error: C044
func setup[] -> before[main] {
}
func main[] {
}
timeline {
    setup[];
    main[];
}
