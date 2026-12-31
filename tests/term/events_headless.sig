/*
 * tests/term/events_headless.sig — the UI loop woken by something other than
 * the terminal: a watched pipe, a message posted from another thread, and a
 * background command's result. tests/harness/term.sig compares what it
 * prints with events_headless.out.
 */
use[std::io];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::sync::thread];
use[term::program];
use[term::ui];

const GOT: i64 = 100;

isolated func slow[n: i64] return[program::Message] {
    return program::message[GOT, n * 2, 0, 0, 0, "from a worker"];
}

func init[model: i64] return[program::Command] {
    return program::background[21, slow];
}

func update[model: i64, m: program::Message] return[program::Command] {
    if[m.kind == GOT] {
        io::print["result ", m.a, " ", m.text, "\n"];
    };
    return program::none_command[];
}

func view[model: i64, dst: i64] {
}

func main[] {
    mut app = ui::app_headless_new[20, 3];
    expr a  = addr[app];

    // a watched descriptor
    mut fds: array[i32, 2];
    @unsafe {
        posix::pipe[bitcast[addr[fds[0]], i64]];
    };
    expr rd = fds[0] as i64;
    expr wr = fds[1] as i64;
    a.watch[rd];
    a.frame[0];
    io::print["ready before a write: ", a.ready[rd], "\n"];
    mut byte: array[u8, 1] = [65];
    @unsafe {
        calls::sys_write[wr, bitcast[addr[byte[0]], i64], 1];
    };
    a.frame[0 - 1];
    io::print["ready after a write: ", a.ready[rd], "\n"];
    a.unwatch[rd];

    // a post from another thread wakes a frame that waits for input
    match a.mailbox[] {
        Ok[box] => {
            expr t = thread::spawn[closure[value[box]][] {
                box.post[program::message[GOT, 7, 0, 0, 0, "posted"]];
            }];
            a.frame[0 - 1];
            mut m: program::Message;
            limit[!a.take_message[addr[m]]] {
                a.frame[0 - 1];
            };
            io::print["message ", m.a, " ", m.text, "\n"];
            thread::join[t];
        },
        Err[e] => { io::print["no mailbox\n"]; },
    };

    // a background command of an attached program
    mut p   = program::new[0, init, update, view, 8];
    expr pp = addr[p];
    a.attach_program[pp];
    io::print["working ", a.working[], "\n"];
    limit[a.working[] > 0] {
        a.frame[0 - 1];
    };
    a.frame[0];
    io::print["working ", a.working[], "\n"];
    a.finish[];
}
