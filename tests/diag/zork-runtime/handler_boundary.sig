// A zork handler also receives an Err that reaches main (book 23.9).
// expect-stdout: caught 1: Broken
// expect-exit: 1
use[std::io];
errset AppError { Broken; }
zork handler Crash {
    op handle[self: Crash, e: Error] {
        io::print["caught ", e.code[], ": ", e.message[], "\n"];
        halt;
    }
}
func main[] return[i64!AppError] {
    return Err[AppError.Broken];
}
