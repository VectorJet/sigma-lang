// A user function can be #[track_caller] too; a tracked function calling
// another keeps the outer call site (book 23.9).
// expect-stderr: error[R012]: bad index
// expect-stderr: track_caller_user.sig:17:
// expect-exit: 12
#[track_caller]
func inner[i: i64] {
    if[i > 2] { panic["bad index"]; };
}
#[track_caller]
func outer[i: i64] {
    inner[i];
}
func main[] return[i64] {
    outer[1];
    inner[0];
    outer[7];
    return 0;
}
