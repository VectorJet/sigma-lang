// Isolated code cannot call through a plain function pointer: its effects
// are unknown (S054).
// expect-error: S054
isolated func apply[f: func[i64] return[i64], v: i64] return[i64] {
    return f[v];
}
func main[] {
}
