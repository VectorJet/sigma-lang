// The type constructors of compile-time Sigma are @make_store and
// @make_enum (book 22.5.1): the old spelling is S111.
// expect-error: S111
@comptime {
    type colour = make_enum[("Red", "Green")];
};
func main[] {
}
