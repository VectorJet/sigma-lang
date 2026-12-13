// A typed info handler: it reads the siginfo and the interrupted context
// through typed pointers and is isolated (no mutable globals), so installing it
// needs no unsafe. The alternate stack is allocated by enable_alt_stack.
// expect-out: ok
use[std::io];
use[std::platform::linux::signal];
use[std::platform::linux::consts];
isolated func on_info[sig: i64, si: ptr[signal::siginfo], uc: ptr[signal::ucontext]] {
    signal::si_signo[si];
    signal::si_code[si];
    signal::context_pc[uc];
    signal::context_sp[uc];
}
func main[] {
    expr stack = signal::enable_alt_stack[65536];
    expr installed = signal::set_info_handler[consts::SIGUSR2, on_info, consts::SA_ONSTACK, 0];
    expr raised = signal::raise[consts::SIGUSR2];
    expr dflt = signal::set_default[consts::SIGUSR2];
    if[stack == 0 && installed == 0 && raised == 0 && dflt == 0] {
        io::print["ok\n"];
    };
}
