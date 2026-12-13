// Execution hooks (book 18.3): the @ spelling, before and after the
// signature, and a hook of a hook (each hook is a step of the graph).
// expect-out: prep setup main bye
use[std::io];
func prep[] -> before[setup] {
    io::print["prep "];
}
@before[main]
func setup[] {
    io::print["setup "];
}
func cleanup[] @after[main] {
    io::print["bye\n"];
}
func main[] {
    io::print["main "];
}
