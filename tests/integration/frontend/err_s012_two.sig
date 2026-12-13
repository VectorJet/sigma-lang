// With two noescape pointer parameters no single source exists, so
// returning one of them is S012 (book 5.9.1, 5.16).
// expect-error: S012
func longer[a: str, b: str] return[str] {
    if[a.len > b.len] {
        return a;
    };
    return b;
}
func main[] {
    expr s = longer["ab", "c"];
}
