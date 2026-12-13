// A recursive type written as a store is fine.
// expect-exit: 3
store Node {
    v: i64;
    next: ptr[Node];
}
type NodeRef = ptr[Node];
func main[] return[i64] {
    expr n = Node[v = 3, next = null];
    return n.v;
}
