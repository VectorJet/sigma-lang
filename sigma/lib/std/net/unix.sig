/*
 * std/net/unix — Linux pathname Unix-domain stream sockets.
 *
 *   mut listener = net::unix_bind["/tmp/service.sock"]?;
 *   mut stream = listener.accept[]?;
 *   stream.write_all["hello"]?;
 *
 * Socket paths are filesystem pathnames (1..107 bytes, no embedded NUL).
 * Linux abstract-namespace names use the separate *_abstract functions:
 *
 *   mut listener = net::unix_bind_abstract["sigma-service"]?;
 *   mut stream = net::unix_connect_abstract["sigma-service"]?;
 *
 * An abstract name (1..107 bytes, NUL allowed) has no filesystem entry and
 * is released when its last socket closes; pass it without the leading NUL.
 *
 * unix_pair[] is socketpair(2). UnixStream.peer_cred[] reads SO_PEERCRED;
 * send_fds / recv_fds (and their _deadline forms) pass descriptors with
 * SCM_RIGHTS. Received descriptors are close-on-exec and owned by the caller.
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::syscall::errno];
use[std::fs::file];
use[std::fs::error];
use[std::net::socket];
use[std::io::concurrency];
use[std::net::async];

func unix_connect[path: str] return[own UnixStream!error::IOError] {
    return unix_connect_any[path, false];
}

func unix_connect_abstract[name: str] return[own UnixStream!error::IOError] {
    return unix_connect_any[name, true];
}

private func unix_connect_any[name: str, is_abstract: bool] return[own UnixStream!error::IOError] {
    expr fd = socket::open[consts::AF_UNIX, consts::SOCK_STREAM | consts::SOCK_CLOEXEC, 0]?;
    match socket::connect_unix_any_raw[fd, name, is_abstract] {
        0 => { return Ok[UnixStream[socket = socket::descriptor_new[fd, consts::AF_UNIX, consts::SOCK_STREAM]?]]; },
        rc => {
            file::close[fd];
            return Err[error::io_error[0 - rc]];
        },
    };
}

// Connect with a shared runtime and an absolute monotonic deadline (0: none).
func unix_connect_deadline[
    rt: noescape concurrency::runtime,
    path: str,
    deadline_ns: i64,
] return[own UnixStream!error::IOError] {
    return unix_connect_deadline_any[rt, path, false, deadline_ns];
}

func unix_connect_abstract_deadline[
    rt: noescape concurrency::runtime,
    name: str,
    deadline_ns: i64,
] return[own UnixStream!error::IOError] {
    return unix_connect_deadline_any[rt, name, true, deadline_ns];
}

private func unix_connect_deadline_any[
    rt: noescape concurrency::runtime,
    name: str,
    is_abstract: bool,
    deadline_ns: i64,
] return[own UnixStream!error::IOError] {
    if[rt.cancel_requested[]] { return Err[error::IOError.Canceled]; };
    if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
        return Err[error::IOError.Timeout];
    };
    expr fd = socket::open[
        consts::AF_UNIX,
        consts::SOCK_STREAM | consts::SOCK_CLOEXEC | consts::SOCK_NONBLOCK,
        0,
    ]?;
    expr rc = socket::connect_unix_any_raw[fd, name, is_abstract];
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
            Err[e] => {
                file::close[fd];
                return Err[e];
            },
        };
    };
    if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
        file::close[fd];
        return Err[error::IOError.Timeout];
    };
    match socket::set_nonblocking[fd, false] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    return Ok[UnixStream[socket = socket::descriptor_new[fd, consts::AF_UNIX, consts::SOCK_STREAM]?]];
}

// Bind a pathname and listen. The listener stays nonblocking so every accept
// retries EAGAIN after readiness rather than trusting a stale poll event.
func unix_bind[path: str] return[own UnixListener!error::IOError] {
    return unix_bind_with[path, 128];
}

func unix_bind_with[path: str, backlog: i64] return[own UnixListener!error::IOError] {
    return unix_bind_any[path, false, backlog];
}

// Bind an abstract-namespace name and listen. EADDRINUSE while another
// socket holds the name; nothing to unlink afterwards.
func unix_bind_abstract[name: str] return[own UnixListener!error::IOError] {
    return unix_bind_any[name, true, 128];
}

func unix_bind_abstract_with[name: str, backlog: i64] return[own UnixListener!error::IOError] {
    return unix_bind_any[name, true, backlog];
}

private func unix_bind_any[name: str, is_abstract: bool, backlog: i64] return[own UnixListener!error::IOError] {
    expr fd = socket::open[
        consts::AF_UNIX,
        consts::SOCK_STREAM | consts::SOCK_CLOEXEC | consts::SOCK_NONBLOCK,
        0,
    ]?;
    match socket::bind_unix_any[fd, name, is_abstract] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    match socket::listen_err[fd, backlog] {
        Ok[n] => {
            return Ok[UnixListener[socket = socket::descriptor_new[fd, consts::AF_UNIX, consts::SOCK_STREAM]?]];
        },
        Err[e] => { file::close[fd]; return Err[e]; },
    };
}

// The peer process as the kernel recorded it at connect / socketpair time.
store UnixCred {
    pid: i64;
    uid: i64;
    gid: i64;
}

// The result of recv_fds: payload bytes, descriptors stored, and whether
// some descriptors were dropped (kernel truncation, or more than fds.len).
store RecvFds {
    bytes:     i64;
    fds:       i64;
    truncated: bool;
}

// A connected pair of Unix stream sockets (socketpair(2)).
func unix_pair[] return[own array[UnixStream, 2]!error::IOError] {
    mut sv: array[i64, 2];
    expr rc = socket::socketpair_unix[sv[..]];
    if[rc < 0] { return Err[error::io_error[0 - rc]]; };
    expr a = match socket::descriptor_new[sv[0], consts::AF_UNIX, consts::SOCK_STREAM] {
        Ok[v] => v,
        Err[e] => { file::close[sv[1]]; return Err[e]; },
    };
    expr b = match socket::descriptor_new[sv[1], consts::AF_UNIX, consts::SOCK_STREAM] {
        Ok[v] => v,
        Err[e] => { mut aa = a; aa.close[]; return Err[e]; },
    };
    return Ok[[UnixStream[socket = a], UnixStream[socket = b]]];
}

store[async::AsyncStream] UnixStream {
    private socket: socket::SocketFd;

    op read[self: UnixStream, buf: mut slice[u8]] return[i64!error::IOError] {
        return file::read[self.socket.raw_fd[], buf];
    }

    op write[self: UnixStream, buf: slice[u8]] return[i64!error::IOError] {
        return file::write[self.socket.raw_fd[], buf];
    }

    op write_all[self: UnixStream, buf: slice[u8]] return[i64!error::IOError] {
        mut done: i64 = 0;
        expr total    = buf.len as i64;
        limit[done < total] {
            expr n = file::write[self.socket.raw_fd[], buf[done until (total as u64)]]?;
            if[n == 0] { return Err[error::IOError.WriteZero]; };
            set done += n;
        };
        return Ok[done];
    }

    op read_deadline[
        self: UnixStream,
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
        self: UnixStream,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::write_fd[rt, lease, buf, deadline_ns];
        lease.close[];
        return result;
    }

    op read_on[self: UnixStream, rt: noescape concurrency::runtime, buf: mut slice[u8]] return[i64!error::IOError] {
        return self.read_deadline[rt, buf, 0];
    }

    op write_on[self: UnixStream, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return self.write_deadline[rt, buf, 0];
    }

    op write_all_on[self: UnixStream, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return async::write_all[addr[self], rt, buf, 0];
    }

    // The descriptor, e.g. to pass with send_fds; it stays owned here.
    op raw_fd[self: UnixStream] return[i64] {
        return self.socket.raw_fd[];
    }

    op peer_cred[self: UnixStream] return[UnixCred!error::IOError] {
        mut c: array[i64, 3];
        expr rc = socket::peer_cred_raw[self.socket.raw_fd[], c[..]];
        if[rc < 0] { return Err[error::io_error[0 - rc]]; };
        return Ok[UnixCred[pid = c[0], uid = c[1], gid = c[2]]];
    }

    // Send buf (at least one byte) with up to 64 descriptors attached. The
    // descriptors stay open here; the receiver gets duplicates. Bytes sent.
    op send_fds[self: UnixStream, buf: slice[u8], fds: slice[i64]] return[i64!error::IOError] {
        limit {
            expr rc = socket::send_fds_raw[self.socket.raw_fd[], buf, fds, 0];
            if[rc >= 0] { return Ok[rc]; };
            if[0 - rc == errno::EINTR] { continue; };
            return Err[error::io_error[0 - rc]];
        };
        return Err[error::IOError.Other];
    }

    // Receive into buf and collect passed descriptors into fds.
    op recv_fds[self: UnixStream, buf: mut slice[u8], fds: mut slice[i64]] return[RecvFds!error::IOError] {
        mut info: array[i64, 2];
        limit {
            expr rc = socket::recv_fds_raw[self.socket.raw_fd[], buf, fds, 0, info[..]];
            if[rc >= 0] { return Ok[RecvFds[bytes = rc, fds = info[0], truncated = info[1] != 0]]; };
            if[0 - rc == errno::EINTR] { continue; };
            return Err[error::io_error[0 - rc]];
        };
        return Err[error::IOError.Other];
    }

    // Runtime-backed forms with an absolute deadline (0: none); they share
    // the lease and per-direction locks with read_deadline / write_deadline.
    op send_fds_deadline[
        self: UnixStream,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        fds: slice[i64],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr locked = lease.lock_write[rt, deadline_ns];
        if[locked != concurrency::FD_READY] {
            lease.close[];
            if[locked == concurrency::FD_TIMEOUT] { return Err[error::IOError.Timeout]; };
            return Err[error::IOError.Canceled];
        };
        mut result: i64!error::IOError = Err[error::IOError.Other];
        limit {
            if[lease.is_closed[]] { set result = Err[error::IOError.Canceled]; break; };
            expr rc = socket::send_fds_raw[lease.raw_fd[], buf, fds, consts::MSG_DONTWAIT];
            if[rc >= 0] { set result = Ok[rc]; break; };
            expr e = 0 - rc;
            if[e == errno::EINTR] { continue; };
            if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] { set result = Err[error::io_error[e]]; break; };
            expr w = async::wait_slice[rt, lease, false, deadline_ns];
            if[w != 0] { set result = Err[w_error[w]]; break; };
        };
        lease.unlock_write[];
        lease.close[];
        return result;
    }

    op recv_fds_deadline[
        self: UnixStream,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        fds: mut slice[i64],
        deadline_ns: i64,
    ] return[RecvFds!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr locked = lease.lock_read[rt, deadline_ns];
        if[locked != concurrency::FD_READY] {
            lease.close[];
            if[locked == concurrency::FD_TIMEOUT] { return Err[error::IOError.Timeout]; };
            return Err[error::IOError.Canceled];
        };
        mut info: array[i64, 2];
        mut result: RecvFds!error::IOError = Err[error::IOError.Other];
        limit {
            if[lease.is_closed[]] { set result = Err[error::IOError.Canceled]; break; };
            expr rc = socket::recv_fds_raw[lease.raw_fd[], buf, fds, consts::MSG_DONTWAIT, info[..]];
            if[rc >= 0] {
                set result = Ok[RecvFds[bytes = rc, fds = info[0], truncated = info[1] != 0]];
                break;
            };
            expr e = 0 - rc;
            if[e == errno::EINTR] { continue; };
            if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] { set result = Err[error::io_error[e]]; break; };
            expr w = async::wait_slice[rt, lease, true, deadline_ns];
            if[w != 0] { set result = Err[w_error[w]]; break; };
        };
        lease.unlock_read[];
        lease.close[];
        return result;
    }

    op shutdown[self: UnixStream, how: i64] return[i64!error::IOError] {
        return socket::to_error[socket::shutdown[self.socket.raw_fd[], how]];
    }

    op try_clone[self: UnixStream] return[own UnixStream!error::IOError] {
        return Ok[UnixStream[socket = self.socket.try_clone[]?]];
    }

    isolated op close[self: own UnixStream] {
        self.socket.close[];
    }
}

store UnixListener {
    private socket: socket::SocketFd;

    // Blocking accept. The fd itself is nonblocking, so spurious readiness
    // and competing acceptors are handled by retrying the syscall.
    op accept[self: UnixListener] return[own UnixStream!error::IOError] {
        limit {
            match socket::accept_unix_raw[self.socket.raw_fd[]] {
                rc => {
                    if[rc >= 0] {
                        return Ok[UnixStream[socket = socket::descriptor_new[
                            rc,
                            consts::AF_UNIX,
                            consts::SOCK_STREAM,
                        ]?]];
                    };
                    expr e = 0 - rc;
                    if[e == errno::EINTR] { continue; };
                    if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] {
                        return Err[error::io_error[e]];
                    };
                    match socket::wait_readable[self.socket.raw_fd[], 0] {
                        Ok[events] => {},
                        Err[e2] => { return Err[e2]; },
                    };
                },
            };
        };
        return Err[error::IOError.Other];
    }

    op accept_deadline_on[
        self: UnixListener,
        rt: noescape concurrency::runtime,
        deadline_ns: i64,
    ] return[own UnixStream!error::IOError] {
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
            expr fd = socket::accept_unix_raw[lease.raw_fd[]];
            if[fd >= 0] {
                if[lease.is_closed[]] {
                    file::close[fd];
                    lease.unlock_read[];
                    lease.close[];
                    return Err[error::IOError.Canceled];
                };
                lease.unlock_read[];
                lease.close[];
                return Ok[UnixStream[socket = socket::descriptor_new[fd, consts::AF_UNIX, consts::SOCK_STREAM]?]];
            };
            expr e = 0 - fd;
            if[lease.is_closed[]] {
                lease.unlock_read[];
                lease.close[];
                return Err[error::IOError.Canceled];
            };
            if[e == errno::EINTR] { continue; };
            if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] {
                lease.unlock_read[];
                lease.close[];
                return Err[error::io_error[e]];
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
        };
        lease.unlock_read[];
        lease.close[];
        return Err[error::IOError.Other];
    }

    op accept_on[self: UnixListener, rt: noescape concurrency::runtime] return[own UnixStream!error::IOError] {
        return self.accept_deadline_on[rt, 0];
    }

    op close[self: own UnixListener] {
        self.socket.close[];
    }
}

private func w_error[w: i64] return[error::IOError] {
    if[w == 1] { return error::IOError.Timeout; };
    return error::IOError.Canceled;
}
