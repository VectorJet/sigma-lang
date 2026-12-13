// Braces inside a @sigil body's strings and comments do not end it (book 28.7).
// expect-out: }{
func main[] return[i64] {
    @sigil {
        // a } in a comment
        # and { in the other kind
        %msg = const ptr(u8) "}{\n"
        %fd = const i64 1
        syscall write %fd, %msg, 3
    }
    return 0;
}
