// func[...] without return[...] is not a function type.
// expect-error: P001
// expect-diag: expected 'return[...]'
func main[] {
    expr f: func[] = addr[main];
}
