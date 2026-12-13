// A block use's names end with the block (book 18.5.7): after it, the
// imported name is undefined.
// expect-error: C020
func f[] return[i64] {
    {
        use[twice from tests::integration::frontend::mods::mathx];
        expr a = twice[1];
    };
    return twice[2];
}
func main[] {
    expr x = f[];
}
