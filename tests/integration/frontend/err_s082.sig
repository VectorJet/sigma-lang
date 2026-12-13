// old[] outside a postcondition is S082.
// expect-error: S082
pre[old[x] > 0]
func f[x: i64] return[i64] {
    return x;
}
func main[] {
}
