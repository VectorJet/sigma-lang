// term::hold: descriptors 1 and 2 go to a memory file while held, the view
// draws on tty_fd[], and the held bytes reach stderr afterwards, in order.
// expect-out: view|held out|held err|after|18
use[std::io];
use[term::hold];
use[std::platform::syscall::calls];

func put[fd: i64, s: str] {
    @unsafe { calls::sys_write[fd, bitcast[s.data, i64], s.len as i64]; };
}

func main[] {
    // stderr becomes a pipe this test reads back
    mut p: array[i32, 2] = [0, 0];
    @unsafe { calls::sys_pipe2[bitcast[addr[p[0]], i64], 0]; };
    expr saved = calls::sys_dup[2];
    calls::sys_dup3[p[1] as i64, 2, 0];

    mut h   = hold::hold_new[];
    expr hp = addr[h];
    mut count: i64 = 0 - 1;
    if[hp.begin[]] {
        put[1, "held out|"];
        put[2, "held err|"];
        put[hp.tty_fd[], "view|"];
        set count = hp.held[];
        hp.end[];
    };
    put[2, "after|"];

    calls::sys_dup3[saved, 2, 0];
    calls::sys_close[p[1] as i64];
    mut buf: array[u8, 256];
    mut n: i64 = 0;
    @unsafe { set n = calls::sys_read[p[0] as i64, bitcast[addr[buf[0]], i64], 256]; };
    io::print[buf[0 until (n as u64)] as str];
    io::println[[count]];
}
