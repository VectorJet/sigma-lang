// Returning the address of a local is a scoped pointer escape (S012).
// expect-error: S012
func leak[] return[ptr[i64]] {
    mut x: i64 = 5;
    return addr[x];
}
func main[] {
    expr p = leak[];
}
