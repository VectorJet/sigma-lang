// Execution hooks (book 18.3): before[main] and after[main] run around
// main, whose i64 is still the exit code.
// expect-out: setup
// expect-out: main
// expect-out: cleanup
// expect-exit: 3
use[std::io];
func setup[] -> before[main] {
    io::out["setup\n"];
}
func cleanup[] -> after[main] {
    io::out["cleanup\n"];
}
func main[] return[i64] {
    io::out["main\n"];
    return 3;
}
