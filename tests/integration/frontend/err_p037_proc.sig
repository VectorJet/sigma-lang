// A procedural form's parse function must read the whole form (book
// 22.17.1, P037 at the first token it left).
// expect-error: P037
syntax item thing => pt;
@comptime func pt[p: parser] return[expr] {
    expr nm = p.ident[];
    return @ast { };
}
thing x y;
func main[] {
}
