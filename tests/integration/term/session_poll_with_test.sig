// term::session poll_with (the terminal and another descriptor together) and
// FLAG_KEY_LINEFEED (Ctrl+J's line feed told apart from Enter's carriage
// return). Pipes stand in for the terminal: no raw mode is needed to parse.
// flags: --test
// args: -q
use[term::session];
use[term::input];
use[std::platform::syscall::calls];

func pipe[] return[array[i32, 2]] {
    mut fds: array[i32, 2] = [0, 0];
    @unsafe { calls::sys_pipe2[bitcast[addr[fds[0]], i64], 0]; };
    return fds;
}

func put[fd: i64, s: str] {
    @unsafe { calls::sys_write[fd, bitcast[s.data, i64], s.len as i64]; };
}

func test_poll_with[] {
    expr keys  = pipe[];
    expr other = pipe[];
    mut state  = session::session_new[];
    expr s     = addr[state];
    set s.in_fd = keys[0] as i64;

    // nothing anywhere: the timeout passes
    test::eq[s.poll_with[other[0] as i64, 20], 0];
    test::check[!s.fd_ready[], "nothing is ready"];

    // the other descriptor only
    put[other[1] as i64, "x"];
    test::eq[s.poll_with[other[0] as i64, 1000], 0];
    test::check[s.fd_ready[], "the other descriptor is ready"];
    mut sink: array[u8, 4];
    @unsafe { calls::sys_read[other[0] as i64, bitcast[addr[sink[0]], i64], 4]; };

    // a key: Enter (CR) and Ctrl+J (LF) both report Enter; only LF is flagged
    put[keys[1] as i64, "\r\n"];
    test::eq[s.poll_with[other[0] as i64, 1000], 2];
    test::check[!s.fd_ready[], "keys alone leave fd_ready false"];
    test::eq[s.code[0], input::KEY_ENTER];
    test::eq[s.code[1], input::KEY_ENTER];
    test::eq[s.flags[0] & input::FLAG_KEY_LINEFEED, 0];
    test::eq[s.flags[1] & input::FLAG_KEY_LINEFEED, input::FLAG_KEY_LINEFEED];
}
