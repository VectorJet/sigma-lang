// An operation reaches main without a handler.
// expect-error: S126
effect e { op get[] return[i64]; }
func a[] return[i64] { return e.get[]; }
func b[] return[i64] { return a[]; }
func main[] return[i64] { return b[]; }
