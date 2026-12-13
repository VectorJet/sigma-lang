// #[track_caller] (book 23.9): require reports the line that called it.
// expect-stderr: error[R012]: need a config
// expect-stderr: require_caller.sig:8:
// expect-exit: 12
use[std::core::errors];
func check[n: i64] {
    n;
    errors::require[n > 3, "need a config"];
}
func main[] return[i64] {
    check[1];
    return 0;
}
