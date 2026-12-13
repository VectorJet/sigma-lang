// `|` in a pattern lists alternatives, never a bitwise or (book 10.9.1).
// expect-exit: 7
func main[] return[i64] {
    expr x: i64 = 3;
    match x {
        1 | 3 => return 7,
        _ => return 0,
    };
}
