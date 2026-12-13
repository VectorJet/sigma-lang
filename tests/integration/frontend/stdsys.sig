// platform/syscall (book 25.3, 25.5.1): portable @sigil bodies, `syscall <name>`
// resolved per target; calls made without an instance.
// expect-out: hello from sys
// expect-exit: 7
use[std::platform::syscall::calls];
@unsafe func main[] {
    expr s = "hello from sys\n";
    expr n = calls::sys_write[1, bitcast[s.data, i64], s.len as i64];
    if[n != 15] {
        calls::sys_exit[1];
    };
    if[calls::sys_getpid[] <= 0] {
        calls::sys_exit[2];
    };
    calls::sys_exit[7];
}
