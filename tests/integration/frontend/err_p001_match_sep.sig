// Match arms are separated by ,
// expect-error: P001
// expect-diag: between match arms
func main[] return[i64] {
    expr x: i64 = 1;
    match x {
        1 => return 1
        _ => return 0,
    };
}
