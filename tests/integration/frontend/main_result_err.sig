// main returning T!E (book 23.8): an Err that reaches main is reported
// by std::zork (stderr) and the exit status is 1.
// expect-out: before
// expect-exit: 1
use[std::io];
use[std::zork];
store ConfigMissing {
    path: str;
    op message[self: ConfigMissing] return[str] { return "config file missing"; }
    op code[self: ConfigMissing] return[i64] { return 2; }
    op fix[self: ConfigMissing] return[str] { return "Create the file."; }
}
func load[] return[i64!ConfigMissing] {
    return Err[ConfigMissing[path = "/etc/app.conf"]];
}
func main[] return[i64!ConfigMissing] {
    io::println[["before"]];
    expr v = load[]?;
    io::println[[v]];
    return Ok[0];
}
