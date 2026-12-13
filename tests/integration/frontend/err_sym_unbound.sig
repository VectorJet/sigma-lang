// @eval needs every symbolic variable bound (S052).
// expect-error: S052
expr f: sym = x * y;
func main[] return[i64] {
    return @eval[f, x = 2];
}
