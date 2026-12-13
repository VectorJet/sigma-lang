// A run-time x[a until b] past the end traps R001 (book 6.10).
// expect-exit: 1
func head_len[xs: slice[i64], n: i64] return[u64] {
    return xs[0 until n].len;
}
func main[] return[i64] {
    expr values: array[i64, 3] = [1, 2, 3];
    return head_len[values[..], 4] as i64;
}
