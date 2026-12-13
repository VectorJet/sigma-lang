// The result of a from-function is rooted at its tightest argument: one
// that points at a local cannot leave the caller (S012, book 5.9.1).
// expect-error: S012
func longer[a: str, b: str] return[str from a, b] {
    if[a.len > b.len] {
        return a;
    };
    return b;
}

func leak[p: str] return[str from p] {
    expr local: array[u8, 3] = [97, 98, 99];
    expr v: slice[u8] = local[0 until 3];
    return longer[p, v as str];
}

func main[] {
    expr x = leak["hello"];
}
