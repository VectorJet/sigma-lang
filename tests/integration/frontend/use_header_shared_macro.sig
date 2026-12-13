// Two headers can expose one function-like macro (book 26.4.3): glibc
// defines WIFEXITED and WEXITSTATUS in both stdlib.h and sys/wait.h. The
// program gets one wrapper for each, and both modules can call it.
// expect-out: 1 3 1 3
use[std::io];
use "sys/wait.h";
use "stdlib.h";
#[unsafe_ffi]
func main[] {
    expr st: i64 = 3 * 256;
    io::print[wait::WIFEXITED[st], " ", wait::WEXITSTATUS[st], " ", stdlib::WIFEXITED[st], " ", stdlib::WEXITSTATUS[st], "\n"];
}
