// derive[G] needs a generator returning @ast declarations (S062).
// expect-error: S062
func helper[] {
}
derive[helper]
store thing {
    v: i64;
}
func main[] {
}
