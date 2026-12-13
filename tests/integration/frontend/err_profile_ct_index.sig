// constant_time: a table lookup indexed by secret bytes (book 17.9.3): S123.
// expect-error: S123
@profile[constant_time]
func sbox[key: slice[u8], tbl: array[u8, 256]] return[u8] {
    expr k = key[0];
    return tbl[k];
}
func main[] {
}
