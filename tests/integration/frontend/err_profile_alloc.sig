// no_alloc: a closure environment on the heap (book 17.9.3): S120.
// expect-error: S120
@profile[no_alloc]
func f[a: u32] return[u32] {
    expr g = closure[value[a]][x: u32] return[u32] {
        return x +% a;
    };
    return a;
}
func main[] {
}
