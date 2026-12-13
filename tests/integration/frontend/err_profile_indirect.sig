// bounded_stack: no call through a function value (book 17.9.3): S119.
// expect-error: S119
@profile[bounded_stack]
func f[g: func[u32] return[u32], a: u32] return[u32] {
    return g[a];
}
func main[] {
}
