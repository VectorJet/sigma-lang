// Signals without unsafe: an isolated handler, masks, pending set. The
// handler cannot touch mutable globals, so it is safe to install.
// expect-out: ok
use[std::io];
use[std::platform::linux::signal];
use[std::platform::linux::consts];
isolated func on_usr1[sig: i64] {
}
func main[] {
    expr installed = signal::set_handler[consts::SIGUSR1, on_usr1, 0, 0];
    expr blocked = signal::set_mask[0, signal::sigset_add[0, consts::SIGUSR1]];
    expr raised = signal::raise[consts::SIGUSR1];
    expr pend = signal::pending[];
    expr isp = signal::sigset_has[pend, consts::SIGUSR1];
    expr unblocked = signal::set_mask[1, signal::sigset_add[0, consts::SIGUSR1]];
    expr dflt = signal::set_default[consts::SIGUSR1];
    if[installed == 0 && blocked == 0 && raised == 0 && isp && unblocked == 0 && dflt == 0] {
        io::print["ok\n"];
    };
}
