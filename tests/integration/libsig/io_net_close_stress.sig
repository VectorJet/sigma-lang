// Stress concurrent close and descriptor reuse for leased async sockets.
//
// tasks:    each round parks a reader on a try_clone, closes every owner, and
//           at once binds a fresh socket that typically reuses the freed fd
//           numbers. The canceled reader must report Canceled and must not
//           consume the new socket's datagram.
// threaded: the main thread blocks in a deadline read (threaded runtime:
//           ppoll on the calling thread) while a second OS thread closes the
//           final owner; the read ends Canceled, and the next connection on
//           the reused fd numbers delivers its data only to its own reader.
// Both phases end with the same number of open descriptors they began with.
// expect-out: tasks rounds 64 canceled 64 reuse 64 fds ok
// expect-out: threaded rounds 32 canceled 32 reuse 32 fds ok
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::thread];
use[std::sync::atomic];
use[std::io::threaded];
use[std::fs::dir];
use[std::fs::error];
use[std::collections::text];
use[std::platform::syscall::calls];

const TASK_ROUNDS: i64   = 64;
const THREAD_ROUNDS: i64 = 32;

func open_fds[] return[i64] {
    match dir::list["/proc/self/fd"] {
        Ok[s] => {
            mut n: i64 = 0;
            over[i = 0 until s.len] { if[s[i] == 10] { set n += 1; }; };
            if[s.len > 0 && s[s.len - 1] != 10] { set n += 1; };
            text::free[s];
            return n;
        },
        Err[e] => { return 0 - 1; },
    };
}

func loopback0[] return[net::SocketAddr] {
    return net::socket_addr_v4[net::ipv4_loopback[], 0];
}

func udp_reader[h: handle, sock: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut s = deref[bitcast[sock, ptr[net::UdpSocket]]];
        mut buf: array[u8, 8];
        match s.recv_on[rt, buf[..]] {
            Ok[n] => { return 0 - 1; },
            Err[e] => {
                if[e == error::IOError.Canceled] { return 1; };
                return 0 - 2;
            },
        };
    };
}

func task_phase[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    expr before = open_fds[];
    mut canceled: i64 = 0;
    mut reused: i64   = 0;
    over[round = 0 until (TASK_ROUNDS as u64)] {
        mut a = net::udp_bind[loopback0[]] catch[e] { io::print["bind failed\n"]; return; };
        mut c = a.try_clone[] catch[e] { io::print["clone failed\n"]; return; };
        @unsafe {
            expr cp = bitcast[addr[c], i64];
            expr reader = io::async_local[i64][addr[tk], closure[value[h], value[cp]][] return[i64] {
                return udp_reader[h, cp];
            }];
            // Park the reader on its lease, then close both owners while it waits.
            rt.yield_now[];
            if[round % 2 == 0] { a.close[]; c.close[]; } else { c.close[]; a.close[]; };
            // A fresh socket now likely receives the just-freed fd numbers.
            mut b = net::udp_bind[loopback0[]] catch[e] { io::print["bind failed\n"]; return; };
            expr baddr = b.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
            b.send_to["x" as slice[u8], baddr] catch[e] { io::print["send failed\n"]; return; };
            expr got = io::await[i64][rt, reader];
            if[got == 1] { set canceled += 1; };
            mut buf: array[u8, 4];
            mut from = net::socket_addr_unspecified[];
            expr deadline = net::deadline_after_ms[1000] catch[e] { 0 };
            match b.recv_from_deadline[rt, buf[..], addr[from], deadline] {
                Ok[n] => { if[n == 1 && buf[0] == 120] { set reused += 1; }; },
                Err[e] => {},
            };
            b.close[];
        };
    };
    tk.deinit[];
    expr after = open_fds[];
    io::print["tasks rounds ", TASK_ROUNDS, " canceled ", canceled, " reuse ", reused];
    if[before == after] { io::print[" fds ok\n"]; } else { io::print[" fds leaked ", before, " -> ", after, "\n"]; };
}

// The closer thread: wait for the main thread to announce its read, give it
// a varying head start (into recv, into ppoll, or mid-slice), then close the
// final owner of the stream the main thread is reading.
isolated @unsafe func closer[sp: i64, flag: i64, delay_ns: i64] {
    limit[atomic::load64[flag] == 0] {};
    threaded::sleep_ns[delay_ns];
    deref[bitcast[sp, ptr[net::UnixStream]]].close[];
}

func thread_phase[name: str] {
    mut th = io::threaded_new[];
    expr rt: io::runtime = addr[th];
    expr before = open_fds[];
    mut listener = net::unix_bind_abstract[name] catch[e] { io::print["bind failed\n"]; return; };
    mut canceled: i64 = 0;
    mut reused: i64   = 0;
    over[round = 0 until (THREAD_ROUNDS as u64)] {
        mut client = net::unix_connect_abstract[name] catch[e] { io::print["connect failed\n"]; return; };
        mut peer = listener.accept[] catch[e] { io::print["accept failed\n"]; return; };
        mut flag: i64 = 0;
        @unsafe {
            expr sp = bitcast[addr[client], i64];
            expr fp = bitcast[addr[flag], i64];
            // At least 2 ms after the flag: the reader's lease (a dup of the
            // fd) exists by then. Closing before it would be a use-after-close
            // of the borrowed handle, not a race the API is meant to resolve.
            expr delay = 2000000 + ((round % 7) as i64) * 1000000;
            expr t = thread::spawn[closure[value[sp], value[fp], value[delay]][] {
                @unsafe { closer[sp, fp, delay]; };
            }];
            mut view_s = deref[bitcast[sp, ptr[net::UnixStream]]];
            mut buf: array[u8, 8];
            expr deadline = net::deadline_after_ms[5000] catch[e] { 0 };
            atomic::store64[fp, 1];
            mut got: i64 = 0;
            match view_s.read_deadline[rt, buf[..], deadline] {
                Ok[n] => { set got = 0 - 1 - n; },
                Err[e] => {
                    if[e == error::IOError.Canceled] { set got = 1; }
                    elif[e == error::IOError.Timeout] { set got = 0 - 20; }
                    else { set got = 0 - 30; };
                },
            };
            thread::join[t];
            if[got == 1] { set canceled += 1; } else { io::print["reader ", got, "\n"]; };
            // Reuse: the next connection's descriptors likely take the numbers
            // just released. Its data must reach only its own reader.
            mut c2 = net::unix_connect_abstract[name] catch[e] { io::print["connect failed\n"]; return; };
            mut p2 = listener.accept[] catch[e] { io::print["accept failed\n"]; return; };
            p2.write_all["r" as slice[u8]] catch[e] { io::print["write failed\n"]; return; };
            mut rbuf: array[u8, 4];
            expr d2 = net::deadline_after_ms[1000] catch[e] { 0 };
            match c2.read_deadline[rt, rbuf[..], d2] {
                Ok[n] => { if[n == 1 && rbuf[0] == 114] { set reused += 1; }; },
                Err[e] => {},
            };
            c2.close[];
            p2.close[];
            peer.close[];
        };
    };
    listener.close[];
    expr after = open_fds[];
    io::print["threaded rounds ", THREAD_ROUNDS, " canceled ", canceled, " reuse ", reused];
    if[before == after] { io::print[" fds ok\n"]; } else { io::print[" fds leaked ", before, " -> ", after, "\n"]; };
}

func main[] {
    task_phase[];
    mut nb: array[u8, 48];
    expr prefix = "sigma-close-stress-" as slice[u8];
    mut n: u64 = 0;
    over[i = 0 until prefix.len] { set nb[n] = prefix[i]; set n += 1; };
    mut pid = calls::sys_getpid[];
    limit[pid > 0] { set nb[n] = (48 + pid % 10) as u8; set n += 1; set pid = pid / 10; };
    thread_phase[nb[0 until n] as str];
}
