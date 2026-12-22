// A function type has no effect set.
// expect-error: P001
func each[f: effect[none] func[i64] return[void]] { f[1]; }
func main[] {}
