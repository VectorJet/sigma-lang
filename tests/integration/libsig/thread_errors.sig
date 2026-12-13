// std::thread M2: try_spawn returns a typed error, available[] is the
// capability query, started[] tells a failed spawn handle apart.
// flags: -C internals
// expect-out: available true | joined 42 | started true | size ok
use[std::io];
use[std::thread];
use[std::sync::atomic];
use[std::sync::thread as sthread];

func main[] {
    io::print["available ", thread::available[]];
    mut cell: i64 = 0;
    @unsafe {
        expr a = bitcast[addr[cell], i64];
        expr t = thread::try_spawn[closure[value[a]][] { @unsafe { atomic::store64[a, 42]; }; }] catch[e] {
            io::print[" spawn failed\n"];
            return;
        };
        thread::join[t];
        io::print[" | joined ", atomic::load64[a]];
        expr h = thread::spawn[closure[][] { }];
        io::print[" | started ", thread::started[h]];
        thread::join[h];
    };
    if[sthread::stack_size[] > 4096] {
        io::print[" | size ok\n"];
    };
}
