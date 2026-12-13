// Async UDP on the task runtime: echo through recv_from_on / send_to_on,
// zero-length datagrams are Ok[0] (not EOF), MSG_PEEK through the deadline
// path, connected recv/send, deadline expiry, cancellation, and a final-owner
// close canceling a pending receive on a try_clone'd handle.
// expect-out: udp echo 4 ping | empty 0 | peek 3 abc then 3 | connected 2 ok | timeout | canceled | close canceled
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::fs::error];

func loopback0[] return[net::SocketAddr] {
    return net::socket_addr_v4[net::ipv4_loopback[], 0];
}

func echo_server[h: handle, sock: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut s = deref[bitcast[sock, ptr[net::UdpSocket]]];
        mut buf: array[u8, 64];
        mut peer = net::socket_addr_unspecified[];
        // Two datagrams: a payload and an empty one, each echoed back.
        mut total: i64 = 0;
        over[i = 0 until 2] {
            expr n = s.recv_from_on[rt, buf[..], addr[peer]] catch[e] { return 0 - 1; };
            s.send_to_on[rt, buf[0 until (n as u64)], peer] catch[e] { return 0 - 2; };
            set total += n;
        };
        return total;
    };
}

func blocked_reader[h: handle, sock: i64] return[i64] {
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

// Client half of each phase runs as a task too: outside a task a socket
// wait blocks the scheduler thread, so the server task would never run.
func echo_client[h: handle, sock: i64, server_addr: net::SocketAddr, out: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut client = deref[bitcast[sock, ptr[net::UdpSocket]]];
        mut buf: array[u8, 64];
        mut from = net::socket_addr_unspecified[];
        client.send_to_on[rt, "ping" as slice[u8], server_addr] catch[e] { return 0 - 1; };
        expr n = client.recv_from_on[rt, buf[..], addr[from]] catch[e] { return 0 - 2; };
        over[i = 0 until n] { set deref[bitcast[out + i, rawptr], u8] = buf[i]; };
        client.send_to_on[rt, "" as slice[u8], server_addr] catch[e] { return 0 - 3; };
        expr z = client.recv_from_on[rt, buf[..], addr[from]] catch[e] { return 0 - 4; };
        if[z != 0] { return 0 - 5; };
        return n;
    };
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];

    mut server = net::udp_bind[loopback0[]] catch[e] { io::print["bind failed\n"]; return; };
    mut client = net::udp_bind[loopback0[]] catch[e] { io::print["bind failed\n"]; return; };
    expr server_addr = server.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    mut out: array[u8, 16];
    @unsafe {
        expr sp = bitcast[addr[server], i64];
        expr cp = bitcast[addr[client], i64];
        expr dst = bitcast[addr[out[0]], i64];
        expr task = io::async_local[i64][addr[tk], closure[value[h], value[sp]][] return[i64] {
            return echo_server[h, sp];
        }];
        expr ctask = io::async_local[i64][addr[tk], closure[value[h], value[cp], value[server_addr], value[dst]][] return[i64] {
            return echo_client[h, cp, server_addr, dst];
        }];
        expr n = io::await[i64][rt, ctask];
        expr served = io::await[i64][rt, task];
        io::print["udp echo ", n, " "];
        over[i = 0 until n] { io::print[out[i] as char]; };
        io::print[" | empty 0"];
        if[served != 4] { io::print[" server ", served]; };
    };

    // Below, data is already queued (or the op must time out / be canceled),
    // so main may call the runtime ops directly.
    // Peek leaves the datagram queued for the following receive.
    mut buf: array[u8, 16];
    mut from = net::socket_addr_unspecified[];
    expr client_addr = client.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    server.send_to_on[rt, "abc" as slice[u8], client_addr] catch[e] { io::print["send failed\n"]; return; };
    expr p = client.peek_from_deadline[rt, buf[..], addr[from], 0] catch[e] { io::print["peek failed\n"]; return; };
    io::print[" | peek ", p, " "];
    over[i = 0 until p] { io::print[buf[i] as char]; };
    expr r = client.recv_from_deadline[rt, buf[..], addr[from], 0] catch[e] { io::print["recv failed\n"]; return; };
    io::print[" then ", r];

    // Connected datagram sockets use recv/send without per-call addresses.
    client.connect[server_addr] catch[e] { io::print["connect failed\n"]; return; };
    server.connect[client_addr] catch[e] { io::print["connect failed\n"]; return; };
    client.send_on[rt, "ok" as slice[u8]] catch[e] { io::print["send failed\n"]; return; };
    expr c = server.recv_on[rt, buf[..]] catch[e] { io::print["recv failed\n"]; return; };
    io::print[" | connected ", c, " "];
    over[i = 0 until c] { io::print[buf[i] as char]; };

    // An absolute deadline bounds an idle receive.
    expr deadline = net::deadline_after_ms[20] catch[e] { io::print["deadline failed\n"]; return; };
    match client.recv_deadline[rt, buf[..], deadline] {
        Ok[n] => { io::print[" | no timeout"]; },
        Err[e] => {
            if[e == error::IOError.Timeout] { io::print[" | timeout"]; } else { io::print[" | wrong error"]; };
        },
    };

    // Cancel a task parked in a receive.
    @unsafe {
        expr cp = bitcast[addr[client], i64];
        expr reader = io::async_local[i64][addr[tk], closure[value[h], value[cp]][] return[i64] {
            return blocked_reader[h, cp];
        }];
        rt.yield_now[];
        rt.yield_now[];
        expr canceled = io::cancel[i64][rt, reader];
        if[canceled == 1] { io::print[" | canceled"]; } else { io::print[" | cancel failed ", canceled]; };
    };

    // Closing the final owner cancels a receive pending on a clone's lease.
    mut clone = client.try_clone[] catch[e] { io::print["clone failed\n"]; return; };
    @unsafe {
        expr cp = bitcast[addr[clone], i64];
        expr reader = io::async_local[i64][addr[tk], closure[value[h], value[cp]][] return[i64] {
            return blocked_reader[h, cp];
        }];
        rt.yield_now[];
        rt.yield_now[];
        client.close[];
        clone.close[];
        expr closed = io::await[i64][rt, reader];
        if[closed == 1] { io::print[" | close canceled\n"]; } else { io::print[" | close failed ", closed, "\n"]; };
    };
    server.close[];
    tk.deinit[];
}
