// An alias cannot recurse behind ptr either: a recursive type is a store.
// expect-error: S101
type Link = ptr[Link];
func main[] {
}
