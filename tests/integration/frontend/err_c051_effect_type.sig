// An effect is not a type.
// expect-error: C051
effect e { op get[] return[i64]; }
func f[x: e] {}
func main[] {}
