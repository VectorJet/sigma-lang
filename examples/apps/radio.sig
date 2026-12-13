/*
 * examples/apps/radio.sig — Space Radio, a tiny TCP-based signal decoder.
 *
 * Terminal A: ./build/radio server 4040
 * Terminal B: ./build/radio tune localhost 4040
 *
 * Type a frequency (88, 101, 144, 404, 777, 9001...) and the remote station
 * decodes it. Type "quit" to disconnect. The server handles clients one at a
 * time; Ctrl-C stops it.
 *
 * This is intentionally built on the typed std::net API: hostname lookup,
 * SocketAddr values, TcpListener, TcpStream, peer addresses and clean stream
 * shutdown. The wire protocol is one UTF-8 line in, one line out.
 */

use[std::io];
use[std::net];
use[std::fs::error];
use[std::process::args];
use[std::core::strings];

// Read one newline-terminated message. TCP is a octet stream, not a message
// transport, so the protocol adds its own line boundary.
func read_line[s: net::TcpStream, buf: mut slice[u8]] return[i64!error::IOError] {
    mut used: i64 = 0;
    limit[used < (buf.len as i64)] {
        mut octet: array[u8, 1];
        expr n = s.read[octet[..]]?;
        if[n == 0] {
            break;
        };
        if[octet[0] == 10] {
            break;
        };
        if[octet[0] != 13] {
            set buf[used] = octet[0];
            set used += 1;
        };
    };
    return Ok[used];
}

// Write one protocol line, handling short TCP writes.
func write_line[s: net::TcpStream, line: str] return[i64!error::IOError] {
    expr a = s.write_all[line as slice[u8]]?;
    expr b = s.write_all["\n" as slice[u8]]?;
    return Ok[a + b];
}

func decode[frequency: str] return[str] {
    if[strings::equal[frequency, "88"]] {
        return "LUNAR FM: the moon is on hold. Your call is important to us.";
    };
    if[strings::equal[frequency, "101"]] {
        return "WHALE RADIO: a blue whale is broadcasting a 12-minute jazz solo.";
    };
    if[strings::equal[frequency, "144"]] {
        return "DISTRESS SIGNAL: a tiny robot needs a larger screwdriver.";
    };
    if[strings::equal[frequency, "404"]] {
        return "SIGNAL NOT FOUND. The universe misplaced this frequency.";
    };
    if[strings::equal[frequency, "777"]] {
        return "FUTURE YOU: ship it. Then go outside and look at a tree.";
    };
    if[strings::equal[frequency, "9001"]] {
        return "POWER LEVEL: OVER 9000. Please lower your antenna.";
    };
    return "STATIC: ...hello? Is anyone out there? We thought we were alone.";
}

func print_peer[s: net::TcpStream] {
    match s.peer_addr[] {
        Ok[peer] => {
            mut buf: array[u8, 128];
            expr n = net::socket_addr_write[peer, buf[..]];
            io::print["incoming signal from ", buf[0 until (n as u64)] as str, "\n"];
        },
        Err[e] => {
            io::print["incoming signal from an unknown address\n"];
        },
    };
}

func serve_client[stream: own net::TcpStream] {
    mut conn = stream;
    print_peer[conn];

    match write_line[conn, "SPACE RADIO // connected. Tune a frequency; 'quit' to leave."] {
        Ok[n] => {},
        Err[e] => {
            conn.close[];
            return;
        },
    };

    mut request_buf: array[u8, 128];
    limit {
        match read_line[conn, request_buf[..]] {
            Ok[n] => {
                if[n == 0] {
                    break;
                };
                expr request = request_buf[0 until (n as u64)] as str;
                mut response = decode[request];
                if[strings::equal[request, "quit"]] {
                    set response = "ROGER THAT. Radio silence. 73.";
                };
                match write_line[conn, response] {
                    Ok[k] => {},
                    Err[e] => { break; },
                };
                if[strings::equal[request, "quit"]] {
                    break;
                };
            },
            Err[e] => {
                break;
            },
        };
    };
    conn.close[];
    io::print["station disconnected\n"];
}

func run_listener[listener: own net::TcpListener] return[i64] {
    mut server = listener;
    match server.local_addr[] {
        Ok[a] => {
            mut buf: array[u8, 128];
            expr n = net::socket_addr_write[a, buf[..]];
            io::print[
                "SPACE RADIO // listening on ",
                buf[0 until (n as u64)] as str,
                "\n",
                "Waiting for transmissions... (Ctrl-C to stop)\n",
            ];
        },
        Err[e] => {
            io::eprint[["radio: could not inspect listener: ", error::describe[e], "\n"]];
            server.close[];
            return 1;
        },
    };

    limit {
        match server.accept[] {
            Ok[stream] => {
                serve_client[stream];
            },
            Err[e] => {
                io::eprint[["radio: accept failed: ", error::describe[e], "\n"]];
                server.close[];
                return 1;
            },
        };
    };
    server.close[];
    return 0;
}

func run_server[port: u16] return[i64] {
    match net::socket_addr_parse["0.0.0.0:4040"] {
        Ok[listen_addr] => {
            expr bind_addr = net::socket_addr_set_port[listen_addr, port];
            match net::tcp_bind[bind_addr] {
                Ok[listener] => { return run_listener[listener]; },
                Err[e] => {
                    io::eprint[["radio: could not bind TCP listener: ", error::describe[e], "\n"]];
                    return 1;
                },
            };
        },
        Err[e] => {
            io::eprint[["radio: internal bind address error\n"]];
            return 1;
        },
    };
}

func run_client_session[stream: own net::TcpStream] return[i64] {
    mut conn = stream;
    mut response_buf: array[u8, 256];
    match read_line[conn, response_buf[..]] {
        Ok[n] => {
            io::print[response_buf[0 until (n as u64)] as str, "\n"];
        },
        Err[e] => {
            io::eprint[["radio: failed to read server greeting\n"]];
            conn.close[];
            return 1;
        },
    };

    mut query: array[u8, 128];
    mut done = false;
    limit[!done] {
        io::print["frequency> "];
        expr n = io::readln[query[..]];
        if[n == 0] {
            set done = true;
        } else {
            expr request = query[0 until (n as u64)] as str;
            match write_line[conn, request] {
                Ok[k] => {},
                Err[e] => {
                    io::eprint[["radio: send failed: ", error::describe[e], "\n"]];
                    set done = true;
                },
            };
            if[!done] {
                match read_line[conn, response_buf[..]] {
                    Ok[got] => {
                        io::print[response_buf[0 until (got as u64)] as str, "\n"];
                    },
                    Err[e] => {
                        io::eprint[["radio: receive failed: ", error::describe[e], "\n"]];
                        set done = true;
                    },
                };
            };
            if[strings::equal[request, "quit"]] {
                set done = true;
            };
        };
    };
    conn.close[];
    return 0;
}

func run_client[host: str, port: u16] return[i64] {
    match net::lookup_host[host, port] {
        Ok[addresses] => {
            if[addresses.count[] == 0] {
                io::eprint[["radio: host resolved to no addresses\n"]];
                return 1;
            };
            match net::tcp_connect[addresses.get[0]] {
                Ok[stream] => { return run_client_session[stream]; },
                Err[e] => {
                    io::eprint[["radio: connection failed: ", error::describe[e], "\n"]];
                    return 1;
                },
            };
        },
        Err[e] => {
            io::eprint[["radio: could not resolve host: ", host, "\n"]];
            return 1;
        },
    };
}

func parse_port[s: str] return[i64] {
    match strings::parse_i64[s] {
        Ok[n] => {
            if[n > 0 && n <= 65535] {
                return n;
            };
        },
        Err[e] => {},
    };
    return 0 - 1;
}

func main[] return[i64] {
    if[args::count[] < 2] {
        io::print["usage:\n  radio server [port]\n  radio tune HOST [port]\n"];
        return 2;
    };

    expr action = args::get[1];
    if[strings::equal[action, "server"]] {
        mut port: i64 = 4040;
        if[args::count[] > 2] {
            set port = parse_port[args::get[2]];
            if[port < 0] {
                io::eprint[["radio: port must be between 1 and 65535\n"]];
                return 2;
            };
        };
        return run_server[port as u16];
    };

    if[strings::equal[action, "tune"]] {
        if[args::count[] < 3] {
            io::print["usage: radio tune HOST [port]\n"];
            return 2;
        };
        mut port: i64 = 4040;
        if[args::count[] > 3] {
            set port = parse_port[args::get[3]];
            if[port < 0] {
                io::eprint[["radio: port must be between 1 and 65535\n"]];
                return 2;
            };
        };
        return run_client[args::get[2], port as u16];
    };

    io::print["usage:\n  radio server [port]\n  radio tune HOST [port]\n"];
    return 2;
}
