// Did-you-mean ranks candidates by fit (book 23.14): 'cont' is one edit from
// both 'font' (the innermost) and 'count', but only count is an i64.
// expect-error: C020
// expect-diag: did you mean 'count'?
func main[] return[i64] {
    expr count: i64 = 4;
    expr font: str = "x";
    return cont;
}
