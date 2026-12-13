use[nested::deep::entry];
use[std::io];
func main[] return[i64] {
    io::print["RootMap ok\n"];
    return entry::run[];
}
