// A function an abort may leave lists the effect.
// expect-error: S129
effect q { abort op out[] return[i64]; }
func a[] return[i64] { return q.out[]; }
func main[] { expr v: i64 = handle { a[] } with { q.out[] => { 1 }, }; }
