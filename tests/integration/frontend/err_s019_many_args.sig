// S019 holds no matter how many arguments precede the conflicting ones.
// expect-error: S019
func copy_into[a0: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64, a7: i64, a8: i64, a9: i64, a10: i64, a11: i64, a12: i64, a13: i64, a14: i64, a15: i64, a16: i64, a17: i64, a18: i64, a19: i64, a20: i64, a21: i64, a22: i64, a23: i64, a24: i64, a25: i64, a26: i64, a27: i64, a28: i64, a29: i64, a30: i64, a31: i64, dst: inout ptr[array[i64, 4]], src: noescape ptr[i64]] {
    set deref[dst][0] = deref[src];
}
func main[] {
    mut data: array[i64, 4] = [1, 2, 3, 4];
    copy_into[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, addr[data], addr[data[1]]];
}
