// An unsigned T | null cannot hold T's maximum: it encodes null (S043).
// expect-error: S043
func main[] {
    expr x: u8 | null = 255;
}
