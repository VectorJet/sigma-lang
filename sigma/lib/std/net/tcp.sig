/*
 * std/net/tcp — TCP streams and listeners, after Rust's std::net::TcpStream
 * and std::net::TcpListener, built on net/socket and fs/file.
 *
 *   mut addr = net::socket_addr_parse["127.0.0.1:8080"]?;
 *   mut l = net::tcp_bind[addr]?;
 *   mut s = l.accept[]?;
 *   mut peer = s.peer_addr[]?;     // the accepted connection's peer
 *   expr n = s.read[buf[..]]?;
 *   s.close[];
 *
 * The descriptor is private, so a TcpStream can only come from tcp_connect
 * or accept, and close consumes it (using a closed stream is S017).
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::syscall::errno];
use[std::fs::file];
use[std::fs::error];
use[std::net::address];
use[std::net::socket];
use[std::io::concurrency];
use[std::io::reader];
use[std::net::async];

func domain_of[a: address::SocketAddr] return[i64] {
    if[address::socket_addr_is_v4[a]] {
        return consts::AF_INET;
    };
    return consts::AF_INET6;
}

// connect to an IPv4 or IPv6 address
func tcp_connect[a: address::SocketAddr] return[own TcpStream!error::IOError] {
    expr fd = socket::open[domain_of[a], consts::SOCK_STREAM | consts::SOCK_CLOEXEC, 0]?;
    match socket::connect_addr[fd, a] {
        Ok[n] => { return Ok[TcpStream[socket = socket::descriptor_new[fd, domain_of[a], consts::SOCK_STREAM]?]]; },
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
}

/*
 * Connect with a monotonic deadline. This is a real connect timeout: the
 * socket is created nonblocking, readiness is awaited with ppoll, and the
 * result is confirmed through SO_ERROR before the descriptor is returned to
 * blocking mode. Zero/negative timeouts are rejected, matching Rust.
 */
func tcp_connect_timeout[a: address::SocketAddr, timeout_ms: i64] return[own TcpStream!error::IOError] {
    if[timeout_ms <= 0] {
        return Err[error::IOError.InvalidInput];
    };
    expr family      = domain_of[a];
    expr fd          = socket::open[family, consts::SOCK_STREAM | consts::SOCK_CLOEXEC | consts::SOCK_NONBLOCK, 0]?;
    expr rc          = socket::connect_addr_raw[fd, a];
    mut revents: i64 = 0;

    if[rc < 0] {
        expr e = 0 - rc;
        if[e != errno::EINPROGRESS && e != errno::EALREADY && e != errno::EINTR] {
            file::close[fd];
            return Err[error::io_error[e]];
        };
        match socket::wait_writable[fd, timeout_ms] {
            Ok[events] => { set revents = events; },
            Err[e2] => {
                file::close[fd];
                return Err[e2];
            },
        };

        // Writable readiness is not proof of a successful connect. Linux
        // reports the pending failure through SO_ERROR (which also clears it).
        match socket::get_int_opt[fd, consts::SOL_SOCKET, consts::SO_ERROR] {
            Ok[so_error] => {
                if[so_error != 0] {
                    file::close[fd];
                    return Err[error::io_error[so_error]];
                };
            },
            Err[e2] => {
                file::close[fd];
                return Err[e2];
            },
        };
        if[(revents & (consts::POLLERR | consts::POLLHUP)) != 0] {
            // Linux normally sets SO_ERROR for these cases. Do not silently
            // report a connection if the kernel supplied no completion error.
            file::close[fd];
            return Err[error::IOError.Other];
        };
    } elif[rc != 0] {
        file::close[fd];
        return Err[error::io_error[0 - rc]];
    };

    match socket::set_nonblocking[fd, false] {
        Ok[n] => {},
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
    return Ok[TcpStream[socket = socket::descriptor_new[fd, family, consts::SOCK_STREAM]?]];
}

// connect through the runtime rt (colourless I/O): the socket connects
// nonblocking and the calling unit waits for completion through rt (a task
// is suspended, not its thread); a cancel request gives Canceled
func tcp_connect_on[rt: noescape concurrency::runtime, a: address::SocketAddr] return[own TcpStream!error::IOError] {
    return tcp_connect_deadline_on[rt, a, 0];
}

// Runtime-backed connect with an absolute monotonic deadline. The writable
// event is only a notification: SO_ERROR confirms the actual connect result.
func tcp_connect_deadline_on[
    rt: noescape concurrency::runtime,
    a: address::SocketAddr,
    deadline_ns: i64,
] return[own TcpStream!error::IOError] {
    if[rt.cancel_requested[]] { return Err[error::IOError.Canceled]; };
    if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
        return Err[error::IOError.Timeout];
    };
    expr family = domain_of[a];
    expr fd     = socket::open[family, consts::SOCK_STREAM | consts::SOCK_CLOEXEC | consts::SOCK_NONBLOCK, 0]?;
    expr rc     = socket::connect_addr_raw[fd, a];
    if[rc < 0] {
        expr e = 0 - rc;
        if[e != errno::EINPROGRESS && e != errno::EALREADY && e != errno::EINTR] {
            file::close[fd];
            return Err[error::io_error[e]];
        };
        expr waited = concurrency::wait_writable_until[rt, fd, deadline_ns];
        if[waited == concurrency::FD_TIMEOUT] {
            file::close[fd];
            return Err[error::IOError.Timeout];
        };
        if[waited == concurrency::FD_CANCELED] {
            file::close[fd];
            return Err[error::IOError.Canceled];
        };
        if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
            file::close[fd];
            return Err[error::IOError.Timeout];
        };
        match socket::get_int_opt[fd, consts::SOL_SOCKET, consts::SO_ERROR] {
            Ok[so_error] => {
                if[so_error != 0] {
                    file::close[fd];
                    return Err[error::io_error[so_error]];
                };
            },
            Err[e2] => {
                file::close[fd];
                return Err[e2];
            },
        };
    };
    if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
        file::close[fd];
        return Err[error::IOError.Timeout];
    };
    match socket::set_nonblocking[fd, false] {
        Ok[n] => {},
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
    return Ok[TcpStream[socket = socket::descriptor_new[fd, family, consts::SOCK_STREAM]?]];
}

// bind and listen; the backlog is the kernel's default of 128
func tcp_bind[a: address::SocketAddr] return[own TcpListener!error::IOError] {
    return tcp_bind_with[a, 128];
}

func tcp_bind_with[a: address::SocketAddr, backlog: i64] return[own TcpListener!error::IOError] {
    // Keep listeners nonblocking so accept always retries after readiness;
    // accepted streams remain blocking unless explicitly changed.
    expr fd = socket::open[
        domain_of[a],
        consts::SOCK_STREAM | consts::SOCK_CLOEXEC | consts::SOCK_NONBLOCK,
        0,
    ]?;
    // Rust and Go both set SO_REUSEADDR on Unix listeners so a restarted
    // server can rebind while old connections sit in TIME_WAIT.
    match socket::set_bool_opt[fd, consts::SOL_SOCKET, consts::SO_REUSEADDR, true] {
        Ok[n] => {},
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
    match socket::bind_addr[fd, a] {
        Ok[n] => {},
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
    match socket::listen_err[fd, backlog] {
        Ok[n] => {
            return Ok[TcpListener[
                socket = socket::descriptor_new[fd, domain_of[a], consts::SOCK_STREAM]?,
                accept_timeout_ms = 0,
            ]];
        },
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
}

store[async::AsyncStream] TcpStream {
    private socket: socket::SocketFd;

    // up to buf.len bytes; 0 at end of stream
    op read[self: TcpStream, buf: mut slice[u8]] return[i64!error::IOError] {
        return file::read[self.socket.raw_fd[], buf];
    }

    // the descriptor, for waiting on it alongside others (poll)
    op raw_fd[self: TcpStream] return[i64] {
        return self.socket.raw_fd[];
    }

    // A reader view of this stream; the TcpStream must remain alive and at a
    // stable address for as long as the reader is used.
    op as_reader[self: noescape ptr[TcpStream]] return[reader::reader] {
        @unsafe {
            return reader::reader_new[bitcast[self, i64], tcp_read_callback];
        };
    }

    // Inspect pending bytes without consuming them (MSG_PEEK).
    op peek[self: TcpStream, buf: mut slice[u8]] return[i64!error::IOError] {
        return socket::peek[self.socket.raw_fd[], buf];
    }

    // read / write through the runtime rt: a task waits for the socket
    // without blocking its thread; a cancel request gives Canceled
    op read_on[self: TcpStream, rt: noescape concurrency::runtime, buf: mut slice[u8]] return[i64!error::IOError] {
        return self.read_deadline[rt, buf, 0];
    }

    // AsyncStream implementation. The operation lease pins a duplicate fd
    // across readiness waits; final-owner close shuts the socket down and
    // wakes this operation without risking descriptor-number reuse.
    op read_deadline[
        self: TcpStream,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::read_fd[rt, lease, buf, deadline_ns];
        lease.close[];
        return result;
    }

    op write_deadline[
        self: TcpStream,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::write_fd[rt, lease, buf, deadline_ns];
        lease.close[];
        return result;
    }

    op write_on[self: TcpStream, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return self.write_deadline[rt, buf, 0];
    }

    op write_all_on[self: TcpStream, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return async::write_all[addr[self], rt, buf, 0];
    }

    // one write call: possibly fewer than buf.len bytes
    op write[self: TcpStream, buf: slice[u8]] return[i64!error::IOError] {
        return file::write[self.socket.raw_fd[], buf];
    }

    // all of buf, looping over short writes
    op write_all[self: TcpStream, buf: slice[u8]] return[i64!error::IOError] {
        mut done: i64 = 0;
        expr total    = buf.len as i64;
        limit[done < total] {
            expr n = file::write[self.socket.raw_fd[], buf[done until (total as u64)]]?;
            if[n == 0] {
                return Err[error::IOError.WriteZero];
            };
            set done += n;
        };
        return Ok[done];
    }

    op local_addr[self: TcpStream] return[address::SocketAddr!error::IOError] {
        return socket::local_addr[self.socket.raw_fd[]];
    }

    op peer_addr[self: TcpStream] return[address::SocketAddr!error::IOError] {
        return socket::peer_addr[self.socket.raw_fd[]];
    }

    // TCP_NODELAY
    op set_nodelay[self: TcpStream, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::IPPROTO_TCP, consts::TCP_NODELAY, on];
    }

    op set_ttl[self: TcpStream, ttl: i64] return[i64!error::IOError] {
        if[self.socket.domain[] == consts::AF_INET] {
            return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_TTL, ttl];
        };
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS, ttl];
    }

    op set_nonblocking[self: TcpStream, on: bool] return[i64!error::IOError] {
        return self.socket.set_nonblocking[on];
    }

    // Milliseconds; zero clears the corresponding timeout.
    op set_read_timeout[self: TcpStream, ms: i64] return[i64!error::IOError] {
        return socket::set_recv_timeout[self.socket.raw_fd[], ms];
    }

    op set_write_timeout[self: TcpStream, ms: i64] return[i64!error::IOError] {
        return socket::set_send_timeout[self.socket.raw_fd[], ms];
    }

    op set_keepalive[self: TcpStream, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::SOL_SOCKET, consts::SO_KEEPALIVE, on];
    }

    // SHUT_RD, SHUT_WR or SHUT_RDWR
    op shutdown[self: TcpStream, how: i64] return[i64!error::IOError] {
        return socket::to_error[socket::shutdown[self.socket.raw_fd[], how]];
    }

    // Duplicate the descriptor; both streams share the same TCP connection.
    op try_clone[self: TcpStream] return[own TcpStream!error::IOError] {
        expr duplicate = self.socket.try_clone[]?;
        return Ok[TcpStream[socket = duplicate]];
    }

    // IPV6_UNICAST_HOPS (Rust's set_hop_limit_v6 / hop_limit_v6)
    op set_hop_limit_v6[self: TcpStream, hops: i64] return[i64!error::IOError] {
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS, hops];
    }

    op hop_limit_v6[self: TcpStream] return[i64!error::IOError] {
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS];
    }

    op ttl[self: TcpStream] return[i64!error::IOError] {
        if[self.socket.domain[] == consts::AF_INET] {
            return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_TTL];
        };
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS];
    }

    // the pending SO_ERROR (cleared by this read); Ok[0] when there is none
    op take_error[self: TcpStream] return[i64!error::IOError] {
        return socket::take_error[self.socket.raw_fd[]];
    }

    // the current timeouts in milliseconds; 0 means none
    op read_timeout[self: TcpStream] return[i64!error::IOError] {
        return socket::recv_timeout[self.socket.raw_fd[]];
    }

    op write_timeout[self: TcpStream] return[i64!error::IOError] {
        return socket::send_timeout[self.socket.raw_fd[]];
    }

    op nodelay[self: TcpStream] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::IPPROTO_TCP, consts::TCP_NODELAY];
    }

    op keepalive[self: TcpStream] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::SOL_SOCKET, consts::SO_KEEPALIVE];
    }

    // SO_LINGER: seconds < 0 turns lingering off (Rust's set_linger)
    op set_linger[self: TcpStream, seconds: i64] return[i64!error::IOError] {
        return socket::set_linger[self.socket.raw_fd[], seconds];
    }

    // -1 when off, else seconds
    op linger[self: TcpStream] return[i64!error::IOError] {
        return socket::linger[self.socket.raw_fd[]];
    }

    // read until buf is full; UnexpectedEof if the stream ends first
    op read_exact[self: TcpStream, buf: mut slice[u8]] return[i64!error::IOError] {
        mut done: i64 = 0;
        expr total    = buf.len as i64;
        limit[done < total] {
            expr n = file::read[self.socket.raw_fd[], buf[done until (total as u64)]]?;
            if[n == 0] {
                return Err[error::IOError.UnexpectedEof];
            };
            set done += n;
        };
        return Ok[done];
    }

    // release the descriptor; the stream is consumed
    op close[self: own TcpStream] {
        self.socket.close[];
    }
}

// reader::reader callback: impl is the address of a live TcpStream.
private @unsafe func tcp_read_callback[impl: i64, dst: i64, len: i64] return[i64] {
    expr stream = bitcast[impl, ptr[TcpStream]];
    mut out     = view[bitcast[dst, ptr[u8]], len];
    match stream.read[out] {
        Ok[n] => { return n; },
        Err[e] => {
            if[e == error::IOError.Timeout || e == error::IOError.WouldBlock] {
                return 0 - errno::EAGAIN;
            };
            return 0 - errno::EIO;
        },
    };
}

// Internal inert value used when moving an owned TcpStream out of a wrapper.
internal func tcp_stream_closed[] return[TcpStream] {
    return TcpStream[socket = socket::descriptor_closed[]];
}

private func accept_ready[
    fd: i64,
    timeout_ms: i64,
    nonblocking: bool,
    peer: noescape ptr[address::SocketAddr],
] return[i64!error::IOError] {
    if[!nonblocking] { return socket::accept_addr[fd, peer]; };
    mut deadline: i64 = 0;
    if[timeout_ms > 0] {
        expr now   = concurrency::now_ns[];
        expr delta = timeout_ms * 1000000;
        if[now > 9223372036854775807 - delta] {
            set deadline = 9223372036854775807;
        } else {
            set deadline = now + delta;
        };
    };
    limit {
        if[deadline != 0 && concurrency::now_ns[] >= deadline] {
            return Err[error::IOError.Timeout];
        };
        match socket::accept_addr[fd, peer] {
            Ok[accepted] => { return Ok[accepted]; },
            Err[e] => {
                if[e == error::IOError.Interrupted] { continue; };
                if[e != error::IOError.WouldBlock] { return Err[e]; };
                mut wait_ms = 0;
                if[deadline != 0] {
                    expr left = deadline - concurrency::now_ns[];
                    if[left <= 0] { return Err[error::IOError.Timeout]; };
                    set wait_ms = (left + 999999) / 1000000;
                };
                match socket::wait_readable[fd, wait_ms] {
                    Ok[events] => { continue; },
                    Err[wait_error] => { return Err[wait_error]; },
                };
            },
        };
    };
    return Err[error::IOError.Other];
}

store TcpListener {
    private socket:                socket::SocketFd;
    private mut accept_timeout_ms: i64;

    // accept one connection; ask the stream for peer_addr afterwards
    op accept[self: TcpListener] return[own TcpStream!error::IOError] {
        mut peer = address::socket_addr_unspecified[];
        expr fd = accept_ready[
            self.socket.raw_fd[],
            self.accept_timeout_ms,
            self.socket.is_nonblocking[],
            addr[peer],
        ]?;
        return Ok[TcpStream[socket = socket::descriptor_new[fd, self.socket.domain[], consts::SOCK_STREAM]?]];
    }

    // accept through the runtime rt: the calling unit waits for a
    // connection without blocking its thread; a cancel request gives Canceled
    op accept_on[self: TcpListener, rt: noescape concurrency::runtime] return[own TcpStream!error::IOError] {
        mut deadline: i64 = 0;
        if[self.accept_timeout_ms > 0] {
            expr now   = concurrency::now_ns[];
            expr delta = self.accept_timeout_ms * 1000000;
            if[now > 9223372036854775807 - delta] {
                set deadline = 9223372036854775807;
            } else {
                set deadline = now + delta;
            };
        };
        return self.accept_deadline_on[rt, deadline];
    }

    // One absolute deadline covers lock acquisition, readiness and every
    // EAGAIN retry. The operation lease keeps close/reuse separate from epoll.
    op accept_deadline_on[
        self: TcpListener,
        rt: noescape concurrency::runtime,
        deadline_ns: i64,
    ] return[own TcpStream!error::IOError] {
        if[!self.socket.is_nonblocking[]] { return Err[error::IOError.InvalidInput]; };
        mut lease   = self.socket.lease[]?;
        expr locked = lease.lock_read[rt, deadline_ns];
        if[locked == concurrency::FD_TIMEOUT] {
            lease.close[];
            return Err[error::IOError.Timeout];
        };
        if[locked == concurrency::FD_CANCELED] {
            lease.close[];
            return Err[error::IOError.Canceled];
        };
        limit {
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                lease.unlock_read[];
                lease.close[];
                return Err[error::IOError.Timeout];
            };
            if[lease.is_closed[]] {
                lease.unlock_read[];
                lease.close[];
                return Err[error::IOError.Canceled];
            };
            mut peer = address::socket_addr_unspecified[];
            match socket::accept_addr[lease.raw_fd[], addr[peer]] {
                Ok[fd] => {
                    if[lease.is_closed[]] {
                        file::close[fd];
                        lease.unlock_read[];
                        lease.close[];
                        return Err[error::IOError.Canceled];
                    };
                    lease.unlock_read[];
                    lease.close[];
                    return Ok[TcpStream[socket = socket::descriptor_new[
                        fd,
                        self.socket.domain[],
                        consts::SOCK_STREAM,
                    ]?]];
                },
                Err[e] => {
                    if[e != error::IOError.WouldBlock && e != error::IOError.Interrupted] {
                        expr was_closed = lease.is_closed[];
                        lease.unlock_read[];
                        lease.close[];
                        if[was_closed] { return Err[error::IOError.Canceled]; };
                        return Err[e];
                    };
                    mut wait_deadline = concurrency::now_ns[] + async::SOCKET_CLOSE_POLL_NS;
                    if[deadline_ns != 0 && deadline_ns < wait_deadline] {
                        set wait_deadline = deadline_ns;
                    };
                    expr waited = concurrency::wait_readable_until[rt, lease.raw_fd[], wait_deadline];
                    if[waited == concurrency::FD_TIMEOUT] {
                        if[lease.is_closed[]] {
                            lease.unlock_read[];
                            lease.close[];
                            return Err[error::IOError.Canceled];
                        };
                        if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                            lease.unlock_read[];
                            lease.close[];
                            return Err[error::IOError.Timeout];
                        };
                        continue;
                    };
                    if[waited == concurrency::FD_CANCELED] {
                        lease.unlock_read[];
                        lease.close[];
                        return Err[error::IOError.Canceled];
                    };
                },
            };
        };
        lease.unlock_read[];
        lease.close[];
        return Err[error::IOError.Other];
    }

    op local_addr[self: TcpListener] return[address::SocketAddr!error::IOError] {
        return socket::local_addr[self.socket.raw_fd[]];
    }

    op set_ttl[self: TcpListener, ttl: i64] return[i64!error::IOError] {
        if[self.socket.domain[] == consts::AF_INET] {
            return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_TTL, ttl];
        };
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS, ttl];
    }

    op set_nonblocking[self: TcpListener, on: bool] return[i64!error::IOError] {
        if[on] {
            match socket::set_recv_timeout[self.socket.raw_fd[], 0] {
                Ok[n] => {},
                Err[e] => { return Err[e]; },
            };
            return self.socket.set_nonblocking[true];
        };
        match self.socket.set_nonblocking[false] {
            Ok[n] => {
                match socket::set_recv_timeout[self.socket.raw_fd[], self.accept_timeout_ms] {
                    Ok[k] => { return Ok[n]; },
                    Err[e] => { return Err[e]; },
                };
            },
            Err[e] => { return Err[e]; },
        };
        return Err[error::IOError.Other];
    }

    // Bound the time spent waiting in accept; zero disables the timeout.
    op set_accept_timeout[self: TcpListener, ms: i64] return[i64!error::IOError] {
        if[ms < 0] { return Err[error::IOError.InvalidInput]; };
        if[!self.socket.is_nonblocking[]] {
            socket::set_recv_timeout[self.socket.raw_fd[], ms]?;
        };
        set self.accept_timeout_ms = ms;
        return Ok[0];
    }

    // Duplicate the listening descriptor; either listener can accept.
    op try_clone[self: TcpListener] return[own TcpListener!error::IOError] {
        expr duplicate = self.socket.try_clone[]?;
        return Ok[TcpListener[
            socket = duplicate,
            accept_timeout_ms = self.accept_timeout_ms,
        ]];
    }

    // IPV6_UNICAST_HOPS (Rust's set_hop_limit_v6 / hop_limit_v6)
    op set_hop_limit_v6[self: TcpListener, hops: i64] return[i64!error::IOError] {
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS, hops];
    }

    op hop_limit_v6[self: TcpListener] return[i64!error::IOError] {
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS];
    }

    op ttl[self: TcpListener] return[i64!error::IOError] {
        if[self.socket.domain[] == consts::AF_INET] {
            return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_TTL];
        };
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS];
    }

    // the pending SO_ERROR (cleared by this read); Ok[0] when there is none
    op take_error[self: TcpListener] return[i64!error::IOError] {
        return socket::take_error[self.socket.raw_fd[]];
    }

    // IPV6_V6ONLY on an IPv6 listener (Rust's set_only_v6 / only_v6)
    op set_only_v6[self: TcpListener, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_V6ONLY, on];
    }

    op only_v6[self: TcpListener] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_V6ONLY];
    }

    // An endless accept iterator (Rust's incoming): next[] accepts the next
    // connection. It borrows the descriptor; close the listener, not this.
    op incoming[self: TcpListener] return[Incoming] {
        return Incoming[
            fd = self.socket.raw_fd[],
            family = self.socket.domain[],
            timeout_ms = self.accept_timeout_ms,
            nonblocking = self.socket.is_nonblocking[],
        ];
    }

    // Like incoming, but the iterator owns the listener (Rust's into_incoming).
    op into_incoming[self: own TcpListener] return[own IntoIncoming] {
        return IntoIncoming[listener = self];
    }

    // the peer of the next connection too (Rust's accept returning (stream, addr))
    op accept_from[self: TcpListener, peer: noescape ptr[address::SocketAddr]] return[own TcpStream!error::IOError] {
        expr fd = accept_ready[
            self.socket.raw_fd[],
            self.accept_timeout_ms,
            self.socket.is_nonblocking[],
            peer,
        ]?;
        return Ok[TcpStream[socket = socket::descriptor_new[fd, self.socket.domain[], consts::SOCK_STREAM]?]];
    }

    op close[self: own TcpListener] {
        self.socket.close[];
    }
}

store Incoming {
    private fd:          i64;
    private family:      i64;
    private timeout_ms:  i64;
    private nonblocking: bool;

    // Rust's Incoming::next, which never returns None
    op next[self: Incoming] return[own TcpStream!error::IOError] {
        mut peer = address::socket_addr_unspecified[];
        expr fd  = accept_ready[self.fd, self.timeout_ms, self.nonblocking, addr[peer]]?;
        return Ok[TcpStream[socket = socket::descriptor_new[fd, self.family, consts::SOCK_STREAM]?]];
    }
}

store IntoIncoming {
    private listener: TcpListener;

    op next[self: IntoIncoming] return[own TcpStream!error::IOError] {
        return self.listener.accept[];
    }

    // release the owned listener
    op close[self: own IntoIncoming] {
        self.listener.close[];
    }
}
