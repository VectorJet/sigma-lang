// a Sigma program built as a static PIE
use[std::io];
mut counter: i64 = 40;
func main[] return[i64] {
    set counter += 2;
    io::print["pie ", counter, "\n"];
    return 0;
}
