// std/io as Sigma code (book 25.5.2): print, println, readln into a stack
// buffer through a noescape parameter, the stdio constants, and io::out.
// stdin: hello sigma
// stdin: second
// expect-out: got 11: hello sigma
// expect-out: got 6: second
// expect-out: eof 0 fd 1
use[std::io];
func main[] {
    mut buf: array[u8, 64];
    mut round: i64 = 0;
    limit[round < 2][round += 1] {
        expr n = io::readln[buf[..]];
        io::print["got ", n, ": "];
        expr text = buf[..n - 1] as str;
        io::println[[text]];
    };
    expr rest = io::readln[buf[..]];
    io::print["eof ", rest, " fd ", io::STDOUT_FILENO, "\n"];
}
