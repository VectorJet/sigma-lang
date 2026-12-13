// An enum store whose variant payload contains it by value has no finite size
// (book 14.10). Indirection through ptr[T] is the fix, so this must be S094 and
// not a codegen recursion.
// expect-error: S094
store[enum] Bad {
    Leaf[i64];
    Node[Bad, Bad];
}
func main[] { }
