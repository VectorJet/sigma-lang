// std::fs names the path of a failed open in the boundary report
// expect-stderr: [Zork][Runtime] error: IOError.NotFound
// expect-stderr:    = note: path: /nonexistent/sigma-test/conf.toml
// expect-exit: 1
use[std::fs];
func main[] return[i64!fs::IOError] {
    expr fd = fs::open["/nonexistent/sigma-test/conf.toml", 0]?;
    return Ok[fd];
}
