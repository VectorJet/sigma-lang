// -C unsafe-pointers (book 5.15) opens the pointer capabilities for the
// whole build.
// flags: -C unsafe-pointers
// expect-out: 4607182418800017408
use[std::io];
func main[] {
    io::print[bitcast[1.0, u64], "\n"];
}
