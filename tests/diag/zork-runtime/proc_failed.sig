// std::process names the failed command and its exit code
// expect-stderr: [Zork][Runtime] error: ProcError.Failed
// expect-stderr:    = note: this command failed: sh -c 'exit 3' (exit code 3)
// expect-exit: 1
use[std::process::cmd];
func main[] return[i64!cmd::ProcError] {
    cmd::set_echo[false];
    mut c = cmd::new[];
    c.args_from[["sh", "-c", "exit 3"]];
    return Ok[c.run[]?];
}
