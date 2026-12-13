// An isolated signal handler shares state with the program through a
// store[sync] global: atomic cells that isolated code may use, whose only
// access is their atomic operations. No unsafe anywhere.
// expect-out: 3 ok
use[std::io];
use[std::sync::atomic];
use[std::platform::linux::signal];
use[std::platform::linux::consts];
mut hits = atomic::atomic_i64_new[0];
isolated func on_usr1[sig: i64] {
    hits.add[1];
}
func main[] {
    expr installed = signal::set_handler[consts::SIGUSR1, on_usr1, 0, 0];
    signal::raise[consts::SIGUSR1];
    signal::raise[consts::SIGUSR1];
    signal::raise[consts::SIGUSR1];
    io::out[hits.get[]];
    if[installed == 0 && hits.get[] == 3] {
        io::print[" ok\n"];
    };
}
