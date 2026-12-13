// Shared[T] and Chan[T] carry any pointer-free value, e.g. a store of integers.
// expect-out: 7 9 ok
use[std::io];
use[std::thread];
use[std::sync::shared];
use[
    Shared,
    Chan,
    shared_new,
    chan_new,
    from std::sync::shared
];
store pair {
    mut a: i64;
    mut b: i64;
}
isolated func bump[p: pair] return[pair] {
    return pair[a = p.a + 1, b = p.b + 1];
}
func body[] return[i64!shared::SharedError] {
    expr cell = shared_new[pair][pair[a = 6, b = 8]]?;
    expr mine = cell.clone[];
    expr t = thread::spawn[closure[move[mine]][] { mine.update[bump]; mine.drop[]; }];
    thread::join[t];
    expr v = cell.get[];
    io::print[v.a, " ", v.b, " "];
    cell.drop[];
    expr ch = chan_new[pair][2]?;
    ch.send[pair[a = 1, b = 2]];
    match ch.recv[] {
        Ok[q] => { if[q.a == 1 && q.b == 2] { io::print["ok\n"]; }; },
        Err[e] => {},
    };
    ch.drop[];
    return Ok[0];
}
func main[] {
    match body[] {
        Ok[v] => {},
        Err[e] => { io::print["failed\n"]; },
    };
}
