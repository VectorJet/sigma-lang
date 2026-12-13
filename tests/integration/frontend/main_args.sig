// main[argc: i64, argv: rawptr[cstr]] (book 18.4): the entry stub's argument
// count and vector reach main, and its i64 is the exit code.
// args: alpha beta gamma
// expect-out: argc 4
// expect-out: 1 alpha
// expect-out: 2 beta
// expect-out: 3 gamma
// expect-exit: 4
use[std::io];
@unsafe func main[argc: i64, argv: rawptr[cstr]] return[i64] {
    io::print["argc ", argc, "\n"];
    over[i = 1 until argc] {
        io::print[i, " ", deref[bitcast[bitcast[argv, i64] + i * 8, rawptr], cstr], "\n"];
    };
    return argc;
}
