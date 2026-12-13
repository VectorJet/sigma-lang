// A shift count past 2^20 folds exactly at compile time (book 21.1); it
// used to be refused quietly and the const fell back to wrapping i64.
// expect-out: 112246103
use[std::io];
const A: i64 = ((1 << 2000000) + 5) % 1000000007;
func main[] {
    io::print[A, "\n"];
}
