// constant_time: secrecy flows through locals and stores (book 17.9.3): S123.
// expect-error: S123
@profile[constant_time, public[n]]
func f[key: slice[u8], n: u64] return[u8] {
    mut buf: array[u8, 4] = [0, 0, 0, 0];
    set buf[0] = key[0];
    expr t = buf[0] ^^ 1;
    limit[t != 0] {
        return 1;
    };
    return 0;
}
func main[] {
}
