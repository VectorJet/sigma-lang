// C keeps struct tags apart from ordinary names, Sigma does not (book
// 26.4.3): glibc's signal.h declares struct sigaction and sigaction(), and
// struct sigstack and sigstack(). Such a tag imports as struct_<tag>, the
// function keeps its name, and unrelated headers that include signal.h
// (sys/wait.h, unistd.h) import together without D024.
// expect-out: 1 1 0
use[std::io];
use "unistd.h";
use "sys/wait.h";
use "signal.h";
#[unsafe_ffi]
func main[] {
    mut sa: signal::struct_sigaction = signal::struct_sigaction[];
    expr big: bool = sizeof[signal::struct_sigaction] > 8;
    expr pid: bool = unistd::getpid[] > 0;
    io::print[big as i32, " ", pid as i32, " ", signal::sigaction[0 - 1, null, null] + 1, "\n"];
}
