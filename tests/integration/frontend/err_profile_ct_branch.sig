// constant_time: a branch on a secret parameter (book 17.9.3): S123.
// expect-error: S123
@profile[constant_time]
func mask[c: bool] return[u32] {
    mut m: u32 = 0;
    if[c] {
        set m = 1;
    };
    return 0 -% m;
}
func main[] {
}
