// A closure using an outer binding it did not capture is S063.
// expect-error: S063
func main[] {
    expr k = 2;
    expr f = closure[][x: i64] return[i64] { return x * k; };
}
