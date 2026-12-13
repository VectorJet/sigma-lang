// Tuple patterns (book 10.9.1): constants, wildcards, bindings, ranges and
// nested tuples, slot by slot; an all-binding pattern is exhaustive.
// expect-exit: 36
func classify[p: tuple[i64, tuple[i64, i64]]] return[i64] {
    match p {
        (0, _) => return 1,
        (1..3, (b, 4)) => return 10 + b,
        (x, (y, z)) => return x + y + z,
    };
}
func main[] return[i64] {
    // 1 + 13 + (5 + 6 + 10) = 35
    expr s = classify[(0, (9, 9))] + classify[(2, (3, 4))] + classify[(5, (6, 10))];
    return s + 1;
}
