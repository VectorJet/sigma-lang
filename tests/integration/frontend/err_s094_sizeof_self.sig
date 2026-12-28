// A store whose array is sized by the store itself has no layout.
// expect-error: S094
const N: i64 = sizeof[Loop] as i64;
store Loop {
    mut xs: array[u8, N];
}
func main[] {
}
