/*
 * std/net/async — one deadline-aware stream contract for TCP and TLS.
 * Deadlines are absolute monotonic nanoseconds; zero means no deadline.
 * Implementations must preserve the deadline across retries, and return
 * IOError.Timeout / Canceled rather than silently restarting a timeout.
 */

mode[functional];

use[std::io::concurrency];
use[std::fs::error];
use[std::net::socket];
use[std::net::address];
use[std::platform::syscall::errno];

// Bound the time spent asleep on a descriptor so a final-owner close is
// observed even for socket kinds (notably listening sockets) whose shutdown
// does not generate a poll/epoll wakeup for duplicated descriptors.
const SOCKET_CLOSE_POLL_NS: i64 = 10000000;

interface AsyncStream {
    // Read up to buf.len bytes. Zero is an orderly stream EOF.
    op read_deadline[
        self: AsyncStream,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError];

    // One write call; a short write is allowed.
    op write_deadline[
        self: AsyncStream,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError];
}

// Convert a relative timeout to an absolute monotonic deadline. Zero disables
// the deadline; negative values are rejected. Very large values saturate.
func deadline_after_ms[timeout_ms: i64] return[i64!error::IOError] {
    if[timeout_ms < 0] { return Err[error::IOError.InvalidInput]; };
    if[timeout_ms == 0] { return Ok[0]; };
    expr now = concurrency::now_ns[];
    if[timeout_ms > 9223372036854] {
        return Ok[9223372036854775807];
    };
    expr delta = timeout_ms * 1000000;
    if[now > 9223372036854775807 - delta] {
        return Ok[9223372036854775807];
    };
    return Ok[now + delta];
}

// One bounded readiness wait for a leased operation after EAGAIN: 0 to retry,
// 1 for the caller's deadline passing, 2 for close or cancellation.
internal func wait_slice[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    readable: bool,
    deadline_ns: i64,
] return[i64] {
    if[lease.is_closed[]] { return 2; };
    mut wait_deadline = concurrency::now_ns[] + SOCKET_CLOSE_POLL_NS;
    if[deadline_ns != 0 && deadline_ns < wait_deadline] {
        set wait_deadline = deadline_ns;
    };
    mut waited: i64 = 0;
    if[readable] {
        set waited = concurrency::wait_readable_until[rt, lease.raw_fd[], wait_deadline];
    } else {
        set waited = concurrency::wait_writable_until[rt, lease.raw_fd[], wait_deadline];
    };
    if[waited == concurrency::FD_CANCELED] { return 2; };
    if[lease.is_closed[]] { return 2; };
    if[waited == concurrency::FD_TIMEOUT && deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
        return 1;
    };
    return 0;
}

// Nonblocking recv loop. Readiness is only a hint: EAGAIN and EINTR retry
// against the same absolute deadline, so spurious events cannot extend it.
private func read_fd_locked[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: mut slice[u8],
    deadline_ns: i64,
] return[i64!error::IOError] {
    if[buf.len == 0] { return Ok[0]; };
    limit {
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr rc = socket::recv_stream_raw[lease.raw_fd[], buf];
        if[rc >= 0] {
            if[rc == 0 && lease.is_closed[]] { return Err[error::IOError.Canceled]; };
            return Ok[rc];
        };
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr e = 0 - rc;
        if[e == errno::EINTR] { continue; };
        if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] {
            return Err[error::io_error[e]];
        };
        mut wait_deadline = concurrency::now_ns[] + SOCKET_CLOSE_POLL_NS;
        if[deadline_ns != 0 && deadline_ns < wait_deadline] {
            set wait_deadline = deadline_ns;
        };
        expr waited = concurrency::wait_readable_until[rt, lease.raw_fd[], wait_deadline];
        if[waited == concurrency::FD_TIMEOUT] {
            if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                return Err[error::IOError.Timeout];
            };
            continue;
        };
        if[waited == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    };
    return Err[error::IOError.Other];
}

internal func read_fd[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: mut slice[u8],
    deadline_ns: i64,
] return[i64!error::IOError] {
    if[buf.len == 0] { return Ok[0]; };
    expr locked = lease.lock_read[rt, deadline_ns];
    if[locked == concurrency::FD_TIMEOUT] { return Err[error::IOError.Timeout]; };
    if[locked == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    expr result = read_fd_locked[rt, lease, buf, deadline_ns];
    lease.unlock_read[];
    return result;
}

// Nonblocking send loop with MSG_NOSIGNAL. Short writes are returned to the
// caller; write_all below retains one deadline across every partial write.
private func write_fd_locked[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: slice[u8],
    deadline_ns: i64,
] return[i64!error::IOError] {
    if[buf.len == 0] { return Ok[0]; };
    limit {
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr rc = socket::send_stream_raw[lease.raw_fd[], buf];
        if[rc >= 0] { return Ok[rc]; };
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr e = 0 - rc;
        if[e == errno::EINTR] { continue; };
        if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] {
            return Err[error::io_error[e]];
        };
        mut wait_deadline = concurrency::now_ns[] + SOCKET_CLOSE_POLL_NS;
        if[deadline_ns != 0 && deadline_ns < wait_deadline] {
            set wait_deadline = deadline_ns;
        };
        expr waited = concurrency::wait_writable_until[rt, lease.raw_fd[], wait_deadline];
        if[waited == concurrency::FD_TIMEOUT] {
            if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                return Err[error::IOError.Timeout];
            };
            continue;
        };
        if[waited == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    };
    return Err[error::IOError.Other];
}

internal func write_fd[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: slice[u8],
    deadline_ns: i64,
] return[i64!error::IOError] {
    if[buf.len == 0] { return Ok[0]; };
    expr locked = lease.lock_write[rt, deadline_ns];
    if[locked == concurrency::FD_TIMEOUT] { return Err[error::IOError.Timeout]; };
    if[locked == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    expr result = write_fd_locked[rt, lease, buf, deadline_ns];
    lease.unlock_write[];
    return result;
}

// Interface-level helpers shared by TCP and TLS callers.
func read_exact[
    stream: noescape AsyncStream,
    rt: noescape concurrency::runtime,
    buf: mut slice[u8],
    deadline_ns: i64,
] return[i64!error::IOError] {
    mut done: i64 = 0;
    expr total    = buf.len as i64;
    limit[done < total] {
        expr n = stream.read_deadline[rt, buf[done until (total as u64)], deadline_ns]?;
        if[n == 0] { return Err[error::IOError.UnexpectedEof]; };
        set done += n;
    };
    return Ok[done];
}

func write_all[
    stream: noescape AsyncStream,
    rt: noescape concurrency::runtime,
    buf: slice[u8],
    deadline_ns: i64,
] return[i64!error::IOError] {
    mut done: i64 = 0;
    expr total    = buf.len as i64;
    limit[done < total] {
        expr n = stream.write_deadline[rt, buf[done until (total as u64)], deadline_ns]?;
        if[n == 0] { return Err[error::IOError.WriteZero]; };
        set done += n;
    };
    return Ok[done];
}

/*
 * ---- datagrams --------------------------------------------------------------------------------
 *
 * Datagram readiness is not stream readiness: a zero-length datagram is a
 * successful receive of 0 bytes, so these helpers never map 0 to EOF. A
 * final-owner close still reports Canceled (shutdown makes recv return 0).
 */

private func recv_dgram_locked[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: mut slice[u8],
    peer: noescape ptr[address::SocketAddr],
    want_peer: bool,
    flags: i64,
    deadline_ns: i64,
] return[i64!error::IOError] {
    limit {
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr rc = socket::recv_dgram_raw[lease.raw_fd[], buf, peer, want_peer, flags];
        if[rc >= 0] {
            if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
            return Ok[rc];
        };
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr e = 0 - rc;
        if[e == errno::EINTR] { continue; };
        if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] {
            return Err[error::io_error[e]];
        };
        mut wait_deadline = concurrency::now_ns[] + SOCKET_CLOSE_POLL_NS;
        if[deadline_ns != 0 && deadline_ns < wait_deadline] {
            set wait_deadline = deadline_ns;
        };
        expr waited = concurrency::wait_readable_until[rt, lease.raw_fd[], wait_deadline];
        if[waited == concurrency::FD_TIMEOUT] {
            if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                return Err[error::IOError.Timeout];
            };
            continue;
        };
        if[waited == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    };
    return Err[error::IOError.Other];
}

// One datagram (or, with MSG_PEEK in flags, a look at the next one). The
// source address is stored through peer when want_peer is set.
internal func recv_dgram[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: mut slice[u8],
    peer: noescape ptr[address::SocketAddr],
    want_peer: bool,
    flags: i64,
    deadline_ns: i64,
] return[i64!error::IOError] {
    expr locked = lease.lock_read[rt, deadline_ns];
    if[locked == concurrency::FD_TIMEOUT] { return Err[error::IOError.Timeout]; };
    if[locked == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    expr result = recv_dgram_locked[rt, lease, buf, peer, want_peer, flags, deadline_ns];
    lease.unlock_read[];
    return result;
}

private func send_dgram_locked[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: slice[u8],
    dest: address::SocketAddr,
    has_dest: bool,
    deadline_ns: i64,
] return[i64!error::IOError] {
    limit {
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr rc = socket::send_dgram_raw[lease.raw_fd[], buf, dest, has_dest];
        if[rc >= 0] { return Ok[rc]; };
        if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
        expr e = 0 - rc;
        if[e == errno::EINTR] { continue; };
        if[e != errno::EAGAIN && e != errno::EWOULDBLOCK && e != errno::ENOBUFS] {
            return Err[error::io_error[e]];
        };
        mut wait_deadline = concurrency::now_ns[] + SOCKET_CLOSE_POLL_NS;
        if[deadline_ns != 0 && deadline_ns < wait_deadline] {
            set wait_deadline = deadline_ns;
        };
        expr waited = concurrency::wait_writable_until[rt, lease.raw_fd[], wait_deadline];
        if[waited == concurrency::FD_TIMEOUT] {
            if[lease.is_closed[]] { return Err[error::IOError.Canceled]; };
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                return Err[error::IOError.Timeout];
            };
            continue;
        };
        if[waited == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    };
    return Err[error::IOError.Other];
}

// One whole datagram; a datagram is never split, so there is no short write.
internal func send_dgram[
    rt: noescape concurrency::runtime,
    lease: noescape socket::SocketLease,
    buf: slice[u8],
    dest: address::SocketAddr,
    has_dest: bool,
    deadline_ns: i64,
] return[i64!error::IOError] {
    expr locked = lease.lock_write[rt, deadline_ns];
    if[locked == concurrency::FD_TIMEOUT] { return Err[error::IOError.Timeout]; };
    if[locked == concurrency::FD_CANCELED] { return Err[error::IOError.Canceled]; };
    expr result = send_dgram_locked[rt, lease, buf, dest, has_dest, deadline_ns];
    lease.unlock_write[];
    return result;
}
