// Identifiers follow Unicode UAX #31 (book 28.7).
// expect-out: 6
use[std::io];
func main[] return[i64] {
    expr café: i64 = 1;
    expr π: i64 = 2;
    expr 名前: i64 = 3;
    io::print[café + π + 名前, "\n"];
    return 0;
}
