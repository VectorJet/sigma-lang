// A handle's address is a private field: user code cannot construct a
// Counter around an arbitrary address (C040, book 18.7).
// expect-error: C040
use[std::sync::shared];
func main[] {
    expr forged = shared::Counter[blk = 4096];
    forged.add[1];
}
