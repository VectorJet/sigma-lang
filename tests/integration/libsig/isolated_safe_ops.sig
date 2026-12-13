// An isolated function uses the typed isolated sync ops and the pure memory
// helpers without being unsafe itself (book 5.13, 17.9.1).
// expect-out: 1 ok
use[std::io];
use[std::sync::atomic];
use[std::sync::mutex];
use[std::core::memory];

isolated func bump[c: noescape ptr[atomic::atomic_i64], n: i64] return[i64] {
    return c.add[n];
}
isolated func critical[m: noescape ptr[mutex::mutex]] return[bool] {
    m.lock[];
    m.unlock[];
    return m.try_lock[];
}
pure func rounded[n: i64] return[i64] {
    return memory::align_up[n, 8];
}
func main[] {
    mut c = atomic::atomic_i64_new[0];
    expr cp = addr[c];
    expr a = bump[cp, 1];
    expr b = bump[cp, 2];
    io::print[b + a, " "];
    mut m = mutex::mutex_new[];
    expr mp = addr[m];
    if[critical[mp] && rounded[5] == 8] {
        io::print["ok\n"];
    };
}
