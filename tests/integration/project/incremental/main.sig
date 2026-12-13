// Separate compilation (book 18.12): every module is compiled once, against
// its imports' interfaces, and recompiled only when its key changes.
use[a];
use[b];
func main[] return[i64] {
    return a::from_a[] + b::from_b[];
}
