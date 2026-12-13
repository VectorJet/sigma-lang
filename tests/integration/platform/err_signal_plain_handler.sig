// The safe set_handler takes only an isolated handler; one that touches
// globals needs set_handler_unchecked, which is unsafe (S007 / S006).
// expect-error: S007
use[std::platform::linux::signal];
use[std::platform::linux::consts];
mut hits: i64 = 0;
func on_usr1[sig: i64] {
    set hits += 1;
}
func main[] {
    expr r = signal::set_handler[consts::SIGUSR1, on_usr1, 0, 0];
}
