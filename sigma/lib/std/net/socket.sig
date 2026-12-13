/*
 * std/net/socket — sockets (book 25.5.9), on std/platform/syscall. The
 * kernel-facing layer: sockaddr byte packing and the syscall addresses stay
 * here; callers above (net/tcp, net/udp) get typed addresses and IOError.
 *
 * The legacy raw functions return the raw syscall result (negative errno),
 * as before. The *_addr functions take net::address::SocketAddr.
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];
use[std::core::bytes];
use[std::fs::error];
use[std::net::address];
use[std::time::clock];
use[std::alloc::heap];
use[std::sync::atomic];
use[std::io::concurrency];

// ---- address byte layout ----------------------------------------------------------------------

private func put_u16_host[buf: mut slice[u8], at: i64, v: i64] {
    set buf[at]     = (v & 255) as u8;
    set buf[at + 1] = ((v >> 8) & 255) as u8;
}

private func put_u32_host[buf: mut slice[u8], at: i64, v: i64] {
    set buf[at]     = (v & 255) as u8;
    set buf[at + 1] = ((v >> 8) & 255) as u8;
    set buf[at + 2] = ((v >> 16) & 255) as u8;
    set buf[at + 3] = ((v >> 24) & 255) as u8;
}

private func get_u16_host[buf: slice[u8], at: i64] return[i64] {
    return (buf[at] as i64) | ((buf[at + 1] as i64) << 8);
}

private func get_u32_host[buf: slice[u8], at: i64] return[i64] {
    return (buf[at] as i64) | ((buf[at + 1] as i64) << 8) |
        ((buf[at + 2] as i64) << 16) | ((buf[at + 3] as i64) << 24);
}

// 64-bit host order (every hosted target here is little-endian).
private func put_u64_host[buf: mut slice[u8], at: i64, v: i64] {
    put_u32_host[buf, at, v & 4294967295];
    put_u32_host[buf, at + 4, (v >> 32) & 4294967295];
}

private func get_u64_host[buf: slice[u8], at: i64] return[i64] {
    return get_u32_host[buf, at] | (get_u32_host[buf, at + 4] << 32);
}

// Write a as the kernel's sockaddr; the length (16 or 28).
func pack_addr[a: address::SocketAddr, buf: mut slice[u8]] return[i64] {
    mut k: i64 = 0;
    limit[k < 28][k += 1] {
        set buf[k] = 0;
    };
    if[address::socket_addr_is_v4[a]] {
        put_u16_host[buf, 0, consts::AF_INET];
        bytes::write_be16_at[buf, 2, address::socket_addr_port[a] as i64];
        set buf[4] = a.v4.ip.octets[0];
        set buf[5] = a.v4.ip.octets[1];
        set buf[6] = a.v4.ip.octets[2];
        set buf[7] = a.v4.ip.octets[3];
        return 16;
    };
    put_u16_host[buf, 0, consts::AF_INET6];
    bytes::write_be16_at[buf, 2, address::socket_addr_port[a] as i64];
    bytes::write_be32_at[buf, 4, a.v6.flowinfo as i64];
    mut s: i64 = 0;
    limit[s < 8][s += 1] {
        bytes::write_be16_at[buf, 8 + s * 2, a.v6.ip.segments[s] as i64];
    };
    put_u32_host[buf, 24, a.v6.scope_id as i64];
    return 28;
}

// Read a sockaddr of len bytes. Invalid families and short buffers are
// InvalidInput rather than a forged address.
func unpack_addr[buf: array[u8, 128], len: i64] return[address::SocketAddr!error::IOError] {
    if[len < 2 || (buf.len as i64) < len] {
        return Err[error::IOError.InvalidInput];
    };
    expr family = get_u16_host[buf, 0];
    if[family == consts::AF_INET] {
        if[len < 16] {
            return Err[error::IOError.InvalidInput];
        };
        return Ok[address::socket_addr_v4[
            address::ipv4_addr[
                buf[4] as i64,
                buf[5] as i64,
                buf[6] as i64,
                buf[7] as i64,
            ],
            bytes::read_be16_at[buf, 2] as u16,
        ]];
    };
    if[family == consts::AF_INET6] {
        if[len < 28] {
            return Err[error::IOError.InvalidInput];
        };
        mut segs: array[u16, 8];
        mut s: i64 = 0;
        limit[s < 8][s += 1] {
            set segs[s] = bytes::read_be16_at[buf, 8 + s * 2] as u16;
        };
        return Ok[address::socket_addr_v6[
            address::Ipv6Addr[segments = segs],
            bytes::read_be16_at[buf, 2] as u16,
            bytes::read_be32_at[buf, 4] as u32,
            get_u32_host[buf, 24] as u32,
        ]];
    };
    return Err[error::IOError.InvalidInput];
}

// ---- shared descriptor owner ------------------------------------------------------------------

/*
 * Common ownership for TCP streams, TCP listeners, and UDP sockets. Protocol
 * wrappers retain their own type-safe methods, while close/dup/family/kind
 * metadata and the raw descriptor live in this one owner.
 * Shared lifetime counters for every descriptor duplicated from one socket.
 * Layout: owners, total references (owners + operation leases), active leases,
 * closed. The block is freed by the last owner/lease reference.
 */
const SOCKET_STATE_BYTES: i64 = 64;
const SOCKET_OWNERS: i64      = 0;
const SOCKET_REFS: i64        = 8;
const SOCKET_ACTIVE: i64      = 16;
const SOCKET_CLOSED: i64      = 24;
const SOCKET_READ_LOCK: i64   = 32;
const SOCKET_WRITE_LOCK: i64  = 40;
const SOCKET_NONBLOCKING: i64 = 48;

store SocketLease {
    private fd:    i64;
    private state: i64;

    op raw_fd[self: SocketLease] return[i64] {
        return self.fd;
    }

    // True once the last owning SocketFd has started shutdown.
    isolated op is_closed[self: SocketLease] return[bool] {
        @unsafe {
            return atomic::load64[self.state + SOCKET_CLOSED] != 0;
        };
    }

    // One reader and one writer may proceed concurrently. Operations in the
    // same direction serialize across every duplicated descriptor.
    isolated op lock_read[
        self: SocketLease,
        rt: noescape concurrency::runtime,
        deadline_ns: i64,
    ] return[i64] {
        limit {
            if[self.is_closed[]] { return concurrency::FD_CANCELED; };
            if[rt.cancel_requested[]] { return concurrency::FD_CANCELED; };
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                return concurrency::FD_TIMEOUT;
            };
            @unsafe {
                if[atomic::compare_exchange64[self.state + SOCKET_READ_LOCK, 0, 1]] {
                    if[self.is_closed[] || rt.cancel_requested[]] {
                        atomic::store64[self.state + SOCKET_READ_LOCK, 0];
                        return concurrency::FD_CANCELED;
                    };
                    if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                        atomic::store64[self.state + SOCKET_READ_LOCK, 0];
                        return concurrency::FD_TIMEOUT;
                    };
                    return concurrency::FD_READY;
                };
            };
            rt.yield_now[];
        };
        return concurrency::FD_CANCELED;
    }

    isolated op unlock_read[self: SocketLease] {
        @unsafe { atomic::store64[self.state + SOCKET_READ_LOCK, 0]; };
    }

    isolated op lock_write[
        self: SocketLease,
        rt: noescape concurrency::runtime,
        deadline_ns: i64,
    ] return[i64] {
        limit {
            if[self.is_closed[]] { return concurrency::FD_CANCELED; };
            if[rt.cancel_requested[]] { return concurrency::FD_CANCELED; };
            if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                return concurrency::FD_TIMEOUT;
            };
            @unsafe {
                if[atomic::compare_exchange64[self.state + SOCKET_WRITE_LOCK, 0, 1]] {
                    if[self.is_closed[] || rt.cancel_requested[]] {
                        atomic::store64[self.state + SOCKET_WRITE_LOCK, 0];
                        return concurrency::FD_CANCELED;
                    };
                    if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
                        atomic::store64[self.state + SOCKET_WRITE_LOCK, 0];
                        return concurrency::FD_TIMEOUT;
                    };
                    return concurrency::FD_READY;
                };
            };
            rt.yield_now[];
        };
        return concurrency::FD_CANCELED;
    }

    isolated op unlock_write[self: SocketLease] {
        @unsafe { atomic::store64[self.state + SOCKET_WRITE_LOCK, 0]; };
    }

    // A lease pins the open file description while an async operation waits.
    // The final SocketFd owner shuts the socket down; that wakes every lease.
    op close[self: own SocketLease] {
        calls::sys_close[self.fd];
        @unsafe {
            atomic::fetch_sub64[self.state + SOCKET_ACTIVE, 1];
            if[atomic::fetch_sub64[self.state + SOCKET_REFS, 1] == 1] {
                heap::default_allocator[].free_addr[self.state, SOCKET_STATE_BYTES, 16];
            };
        };
    }
}

store SocketFd {
    private fd:        i64;
    private family_id: i64;
    private kind_id:   i64;
    private state:     i64;

    op raw_fd[self: SocketFd] return[i64] {
        return self.fd;
    }

    op domain[self: SocketFd] return[i64] {
        return self.family_id;
    }

    op socket_kind[self: SocketFd] return[i64] {
        return self.kind_id;
    }

    isolated op is_nonblocking[self: SocketFd] return[bool] {
        if[self.state == 0] { return false; };
        @unsafe {
            return atomic::load64[self.state + SOCKET_NONBLOCKING] != 0;
        };
    }

    // File status flags are shared by dup'd descriptors, so mirror the mode
    // in the shared state block rather than keeping per-wrapper booleans.
    op set_nonblocking[self: SocketFd, on: bool] return[i64!error::IOError] {
        if[self.state == 0] { return Err[error::IOError.BadDescriptor]; };
        expr flags = calls::sys_fcntl[self.fd, consts::F_GETFL, 0];
        if[flags < 0] { return Err[error::io_error[0 - flags]]; };
        mut next = flags;
        if[on] {
            set next = flags | consts::O_NONBLOCK;
        } else {
            set next = flags & (0 - 1 - consts::O_NONBLOCK);
        };
        expr rc = calls::sys_fcntl[self.fd, consts::F_SETFL, next];
        if[rc < 0] { return Err[error::io_error[0 - rc]]; };
        @unsafe {
            atomic::store64[self.state + SOCKET_NONBLOCKING, on as i64];
        };
        return Ok[0];
    }

    // Duplicate the descriptor, not the socket state. Both descriptors refer
    // to the same underlying socket; closing either one leaves the other live.
    op try_clone[self: SocketFd] return[own SocketFd!error::IOError] {
        if[self.state == 0] { return Err[error::IOError.BadDescriptor]; };
        expr r = calls::sys_fcntl[self.fd, consts::F_DUPFD_CLOEXEC, 0];
        if[r < 0] {
            return Err[error::io_error[0 - r]];
        };
        @unsafe {
            atomic::fetch_add64[self.state + SOCKET_OWNERS, 1];
            atomic::fetch_add64[self.state + SOCKET_REFS, 1];
        };
        return Ok[SocketFd[fd = r, family_id = self.family_id, kind_id = self.kind_id, state = self.state]];
    }

    // Pin this socket for one in-flight operation. A distinct descriptor
    // prevents close/reuse of the caller's fd from redirecting a stale wait.
    internal op lease[self: SocketFd] return[own SocketLease!error::IOError] {
        if[self.state == 0] { return Err[error::IOError.BadDescriptor]; };
        expr r = calls::sys_fcntl[self.fd, consts::F_DUPFD_CLOEXEC, 0];
        if[r < 0] {
            return Err[error::io_error[0 - r]];
        };
        @unsafe {
            atomic::fetch_add64[self.state + SOCKET_ACTIVE, 1];
            atomic::fetch_add64[self.state + SOCKET_REFS, 1];
        };
        return Ok[SocketLease[fd = r, state = self.state]];
    }

    // The owner is consumed so the same descriptor cannot be closed twice.
    isolated op close[self: own SocketFd] {
        if[self.state != 0] {
            @unsafe {
                if[atomic::fetch_sub64[self.state + SOCKET_OWNERS, 1] == 1] {
                    atomic::store64[self.state + SOCKET_CLOSED, 1];
                    // Only the final owner shuts down the shared connection;
                    // closing one try_clone must not disturb the others.
                    calls::sys_shutdown[self.fd, consts::SHUT_RDWR];
                };
            };
            calls::sys_close[self.fd];
            @unsafe {
                if[atomic::fetch_sub64[self.state + SOCKET_REFS, 1] == 1] {
                    heap::default_allocator[].free_addr[self.state, SOCKET_STATE_BYTES, 16];
                };
            };
            return;
        };
        calls::sys_close[self.fd];
    }
}

func descriptor_new[fd: i64, family: i64, kind: i64] return[SocketFd!error::IOError] {
    if[fd < 0] {
        return Ok[SocketFd[fd = fd, family_id = family, kind_id = kind, state = 0]];
    };
    mut allocator = heap::default_allocator[];
    match allocator.alloc_addr[SOCKET_STATE_BYTES, 16] {
        Ok[state] => {
            @unsafe {
                atomic::store64[state + SOCKET_OWNERS, 1];
                atomic::store64[state + SOCKET_REFS, 1];
                atomic::store64[state + SOCKET_ACTIVE, 0];
                atomic::store64[state + SOCKET_CLOSED, 0];
                atomic::store64[state + SOCKET_READ_LOCK, 0];
                atomic::store64[state + SOCKET_WRITE_LOCK, 0];
                expr flags           = calls::sys_fcntl[fd, consts::F_GETFL, 0];
                mut nonblocking: i64 = 0;
                if[flags >= 0 && (flags & consts::O_NONBLOCK) != 0] {
                    set nonblocking = 1;
                };
                atomic::store64[state + SOCKET_NONBLOCKING, nonblocking];
            };
            return Ok[SocketFd[fd = fd, family_id = family, kind_id = kind, state = state]];
        },
        Err[e] => {
            calls::sys_close[fd];
            return Err[error::IOError.OutOfMemory];
        },
    };
}

// Inert placeholder used when an owning wrapper moves its live descriptor out.
func descriptor_closed[] return[SocketFd] {
    return SocketFd[fd = 0 - 1, family_id = consts::AF_UNIX, kind_id = consts::SOCK_STREAM, state = 0];
}

// ---- legacy raw operations --------------------------------------------------------------------

func socket[domain: i64, sock_type: i64, protocol: i64] return[i64] {
    return calls::sys_socket[domain, sock_type, protocol];
}

// connect to an IPv4 address; 0, or -errno
func connect[fd: i64, a: address::inet] return[i64] {
    mut sa = a;
    @unsafe {
        return calls::sys_connect[fd, bitcast[addr[sa], i64], 16];
    };
}

// bind to an IPv4 address; 0, or -errno
func bind[fd: i64, a: address::inet] return[i64] {
    mut sa = a;
    @unsafe {
        return calls::sys_bind[fd, bitcast[addr[sa], i64], 16];
    };
}

func listen[fd: i64, backlog: i64] return[i64] {
    return calls::sys_listen[fd, backlog];
}

// accept a connection; its descriptor, or -errno
func accept[fd: i64] return[i64] {
    return calls::sys_accept[fd, 0, 0];
}

// accept a connection and store the peer's address
func accept_from[fd: i64, peer: noescape ptr[address::inet]] return[i64] {
    mut plen: i64 = 16;
    @unsafe {
        return calls::sys_accept[fd, bitcast[peer, i64], bitcast[addr[plen], i64]];
    };
}

func read[fd: i64, buf: mut slice[u8]] return[i64] {
    if[buf.len == 0] {
        return 0;
    };
    @unsafe {
        return calls::sys_read[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

func write[fd: i64, buf: slice[u8]] return[i64] {
    if[buf.len == 0] {
        return 0;
    };
    @unsafe {
        return calls::sys_write[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

// Nonblocking stream operations used by net::async. MSG_DONTWAIT is per-call,
// so async I/O does not mutate O_NONBLOCK on descriptors shared by try_clone.
func recv_stream_raw[fd: i64, buf: mut slice[u8]] return[i64] {
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] { set data = bitcast[addr[buf[0]], i64]; };
        return calls::sys_recvfrom[fd, data, buf.len as i64, consts::MSG_DONTWAIT, 0, 0];
    };
}

func send_stream_raw[fd: i64, buf: slice[u8]] return[i64] {
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] { set data = bitcast[addr[buf[0]], i64]; };
        return calls::sys_sendto[
            fd,
            data,
            buf.len as i64,
            consts::MSG_DONTWAIT | consts::MSG_NOSIGNAL,
            0,
            0,
        ];
    };
}

// Nonblocking datagram operations used by the async UDP path. They return
// the raw syscall result (negative errno). A zero-length datagram is a valid
// receive of length 0, never an EOF; empty buffers keep a valid pointer.
func recv_dgram_raw[
    fd: i64,
    buf: mut slice[u8],
    peer: noescape ptr[address::SocketAddr],
    want_peer: bool,
    flags: i64,
] return[i64] {
    mut sa: array[u8, 128];
    mut len: i64  = 128;
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] { set data = bitcast[addr[buf[0]], i64]; };
        if[!want_peer] {
            return calls::sys_recvfrom[fd, data, buf.len as i64, flags | consts::MSG_DONTWAIT, 0, 0];
        };
        expr rc = calls::sys_recvfrom[
            fd,
            data,
            buf.len as i64,
            flags | consts::MSG_DONTWAIT,
            bitcast[addr[sa[0]], i64],
            bitcast[addr[len], i64],
        ];
        if[rc < 0] { return rc; };
        match unpack_addr[sa, len] {
            Ok[a] => { set deref[peer] = a; },
            Err[e] => { return 0 - errno::EAFNOSUPPORT; },
        };
        return rc;
    };
}

func send_dgram_raw[fd: i64, buf: slice[u8], dest: address::SocketAddr, has_dest: bool] return[i64] {
    mut sa: array[u8, 32];
    mut n: i64 = 0;
    if[has_dest] { set n = pack_addr[dest, sa[..]]; };
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] { set data = bitcast[addr[buf[0]], i64]; };
        expr flags = consts::MSG_DONTWAIT | consts::MSG_NOSIGNAL;
        if[!has_dest] {
            return calls::sys_sendto[fd, data, buf.len as i64, flags, 0, 0];
        };
        return calls::sys_sendto[fd, data, buf.len as i64, flags, bitcast[addr[sa[0]], i64], n];
    };
}

// Build Linux sockaddr_un for pathname sockets. Abstract namespace addresses
// use pack_unix_abstract below, selected explicitly by the caller. sun_path is 108 bytes,
// including its terminating NUL, so paths are limited to 107 bytes.
private func pack_unix_path[path: str, out: mut slice[u8]] return[i64!error::IOError] {
    if[path.len == 0 || path.len > 107 || out.len < 110] {
        return Err[error::IOError.InvalidInput];
    };
    over[i = 0 until 110] { set out[i] = 0; };
    set out[0] = consts::AF_UNIX as u8;
    set out[1] = 0;
    over[i = 0 until path.len] {
        if[path[i] == 0] { return Err[error::IOError.InvalidInput]; };
        set out[i + 2] = path[i];
    };
    return Ok[(path.len as i64) + 3];
}

/*
 * Linux abstract-namespace sockaddr_un: sun_path[0] = NUL, then the name
 * bytes (1..107, NULs allowed); addrlen covers exactly family + NUL + name,
 * with no terminator. The name is not a filesystem entry and vanishes with
 * the last socket bound to it.
 */
private func pack_unix_abstract[name: str, out: mut slice[u8]] return[i64!error::IOError] {
    if[name.len == 0 || name.len > 107 || out.len < 110] {
        return Err[error::IOError.InvalidInput];
    };
    over[i = 0 until 110] { set out[i] = 0; };
    set out[0] = consts::AF_UNIX as u8;
    over[i = 0 until name.len] { set out[i + 3] = name[i]; };
    return Ok[(name.len as i64) + 3];
}

private func pack_unix_any[name: str, is_abstract: bool, out: mut slice[u8]] return[i64!error::IOError] {
    if[is_abstract] { return pack_unix_abstract[name, out]; };
    return pack_unix_path[name, out];
}

func bind_unix_any[fd: i64, name: str, is_abstract: bool] return[i64!error::IOError] {
    mut sun: array[u8, 110];
    expr n = pack_unix_any[name, is_abstract, sun[..]]?;
    @unsafe {
        return to_error[calls::sys_bind[fd, bitcast[addr[sun[0]], i64], n]];
    };
}

func connect_unix_any_raw[fd: i64, name: str, is_abstract: bool] return[i64] {
    mut sun: array[u8, 110];
    expr n = match pack_unix_any[name, is_abstract, sun[..]] {
        Ok[v] => v,
        Err[e] => { return 0 - errno::EINVAL; },
    };
    @unsafe {
        return calls::sys_connect[fd, bitcast[addr[sun[0]], i64], n];
    };
}

// ---- Unix-domain credentials and descriptor passing ----

// SO_PEERCRED: the peer's (pid, uid, gid) as the kernel recorded them at
// connect / socketpair time.
func peer_cred_raw[fd: i64, out: mut slice[i64]] return[i64] {
    mut cred: array[u32, 3];
    mut len: u32 = 12;
    @unsafe {
        expr rc = calls::sys_getsockopt[
            fd,
            consts::SOL_SOCKET,
            consts::SO_PEERCRED,
            bitcast[addr[cred[0]], i64],
            bitcast[addr[len], i64],
        ];
        if[rc < 0] { return rc; };
    };
    set out[0] = (cred[0] as i32) as i64;
    set out[1] = cred[1] as i64;
    set out[2] = cred[2] as i64;
    return 0;
}

// Most descriptors one sendmsg / recvmsg carries here (the kernel allows 253).
const MAX_PASS_FDS: i64 = 64;
// cmsghdr (len: size_t, level: i32, type: i32) + MAX_PASS_FDS i32s, 8-aligned.
const CMSG_HEADER: i64 = 16;
const CMSG_CAP: i64    = 16 + 64 * 4;

// struct msghdr / iovec on LP64 Linux (amd64, arm64, rv64): 56 and 16 bytes.
private func build_msghdr[msg: mut slice[i64], iov: noescape ptr[array[i64, 2]], control: i64, control_len: i64] {
    over[i = 0 until 7] { set msg[i] = 0; };
    @unsafe {
        set msg[2] = bitcast[iov, i64]; // msg_iov
    };
    set msg[3] = 1;           // msg_iovlen
    set msg[4] = control;     // msg_control
    set msg[5] = control_len; // msg_controllen
}

// sendmsg one buffer with SCM_RIGHTS fds; raw result. flags adds to
// MSG_NOSIGNAL (e.g. MSG_DONTWAIT).
func send_fds_raw[fd: i64, buf: slice[u8], fds: slice[i64], flags: i64] return[i64] {
    if[buf.len == 0 || fds.len == 0 || (fds.len as i64) > MAX_PASS_FDS] { return 0 - errno::EINVAL; };
    mut control: array[u8, 272];
    over[i = 0 until 272] { set control[i] = 0; };
    expr data_len = (fds.len as i64) * 4;
    expr cmsg_len = CMSG_HEADER + data_len;
    expr space    = CMSG_HEADER + ((data_len + 7) / 8) * 8;
    put_u64_host[control[..], 0, cmsg_len];
    put_u32_host[control[..], 8, consts::SOL_SOCKET];
    put_u32_host[control[..], 12, consts::SCM_RIGHTS];
    over[i = 0 until fds.len] {
        if[fds[i] < 0] { return 0 - errno::EBADF; };
        put_u32_host[control[..], CMSG_HEADER + (i as i64) * 4, fds[i]];
    };
    mut iov: array[i64, 2];
    mut msg: array[i64, 7];
    @unsafe {
        set iov[0] = bitcast[addr[buf[0]], i64];
        set iov[1] = buf.len as i64;
        build_msghdr[msg[..], addr[iov], bitcast[addr[control[0]], i64], space];
        return calls::sys_sendmsg[fd, bitcast[addr[msg[0]], i64], flags | consts::MSG_NOSIGNAL];
    };
}

/*
 * recvmsg into buf, collecting SCM_RIGHTS descriptors (close-on-exec) into
 * fds. Raw byte count (or -errno); out[0] = descriptors stored, out[1] = 1
 * when the control data was truncated (the kernel closed the excess fds).
 * Received descriptors beyond fds.len are closed here.
 */
func recv_fds_raw[fd: i64, buf: mut slice[u8], fds: mut slice[i64], flags: i64, out: mut slice[i64]] return[i64] {
    set out[0] = 0;
    set out[1] = 0;
    mut control: array[u8, 272];
    over[i = 0 until 272] { set control[i] = 0; };
    mut iov: array[i64, 2];
    mut msg: array[i64, 7];
    mut empty: u8 = 0;
    mut rc: i64   = 0;
    @unsafe {
        set iov[0] = bitcast[addr[empty], i64];
        if[buf.len > 0] { set iov[0] = bitcast[addr[buf[0]], i64]; };
        set iov[1] = buf.len as i64;
        build_msghdr[msg[..], addr[iov], bitcast[addr[control[0]], i64], CMSG_CAP];
        set rc = calls::sys_recvmsg[fd, bitcast[addr[msg[0]], i64], flags | consts::MSG_CMSG_CLOEXEC];
    };
    if[rc < 0] { return rc; };
    expr msg_flags = msg[6] & 4294967295;
    if[(msg_flags & consts::MSG_CTRUNC) != 0] { set out[1] = 1; };
    // Walk the cmsg chain.
    expr control_len = msg[5];
    mut at: i64      = 0;
    mut stored: i64  = 0;
    limit[at + CMSG_HEADER <= control_len] {
        expr clen  = get_u64_host[control[..], at];
        expr level = get_u32_host[control[..], at + 8];
        expr kind  = get_u32_host[control[..], at + 12];
        if[clen < CMSG_HEADER || at + clen > control_len] { break; };
        if[level == consts::SOL_SOCKET && kind == consts::SCM_RIGHTS] {
            expr n = (clen - CMSG_HEADER) / 4;
            over[i = 0 until (n as u64)] {
                expr got = get_u32_host[control[..], at + CMSG_HEADER + (i as i64) * 4];
                if[stored < (fds.len as i64)] {
                    set fds[stored] = got;
                    set stored += 1;
                } else {
                    calls::sys_close[got];
                    set out[1] = 1;
                };
            };
        };
        set at += ((clen + 7) / 8) * 8;
    };
    set out[0] = stored;
    return rc;
}

// A connected AF_UNIX stream pair, both close-on-exec.
func socketpair_unix[out: mut slice[i64]] return[i64] {
    mut sv: array[i32, 2];
    @unsafe {
        expr rc = calls::sys_socketpair[
            consts::AF_UNIX,
            consts::SOCK_STREAM | consts::SOCK_CLOEXEC,
            0,
            bitcast[addr[sv[0]], i64],
        ];
        if[rc < 0] { return rc; };
    };
    set out[0] = sv[0] as i64;
    set out[1] = sv[1] as i64;
    return 0;
}

func bind_unix[fd: i64, path: str] return[i64!error::IOError] {
    mut sun: array[u8, 110];
    expr n = pack_unix_path[path, sun[..]]?;
    @unsafe {
        return to_error[calls::sys_bind[fd, bitcast[addr[sun[0]], i64], n]];
    };
}

func connect_unix_raw[fd: i64, path: str] return[i64] {
    mut sun: array[u8, 110];
    expr n = match pack_unix_path[path, sun[..]] {
        Ok[v] => v,
        Err[e] => { return 0 - errno::EINVAL; },
    };
    @unsafe {
        return calls::sys_connect[fd, bitcast[addr[sun[0]], i64], n];
    };
}

// The listener is nonblocking, but accepted stream descriptors remain in
// blocking mode (accept4 does not inherit O_NONBLOCK from the listener).
func accept_unix_raw[fd: i64] return[i64] {
    return calls::sys_accept4[fd, 0, 0, consts::SOCK_CLOEXEC];
}

func close[fd: i64] return[i64] {
    return calls::sys_close[fd];
}

func shutdown[fd: i64, how: i64] return[i64] {
    return calls::sys_shutdown[fd, how];
}

// SO_REUSEADDR, so a listening port can be bound again at once
func reuse_addr[fd: i64] return[i64] {
    @unsafe {
        mut one: i32 = 1;
        return calls::sys_setsockopt[fd, consts::SOL_SOCKET, consts::SO_REUSEADDR, bitcast[addr[one], i64], 4];
    };
}

// ---- typed operations -------------------------------------------------------------------------

func to_error[rc: i64] return[i64!error::IOError] {
    if[rc < 0] {
        return Err[error::io_error[0 - rc]];
    };
    return Ok[rc];
}

// a new descriptor, or the errno
func open[domain: i64, sock_type: i64, protocol: i64] return[i64!error::IOError] {
    return to_error[socket[domain, sock_type, protocol]];
}

func bind_addr[fd: i64, a: address::SocketAddr] return[i64!error::IOError] {
    mut buf: array[u8, 32];
    expr n = pack_addr[a, buf[..]];
    @unsafe {
        return to_error[calls::sys_bind[fd, bitcast[addr[buf[0]], i64], n]];
    };
}

func connect_addr[fd: i64, a: address::SocketAddr] return[i64!error::IOError] {
    mut buf: array[u8, 32];
    expr n = pack_addr[a, buf[..]];
    @unsafe {
        return to_error[calls::sys_connect[fd, bitcast[addr[buf[0]], i64], n]];
    };
}

// Raw connect result for nonblocking connection setup. Unlike connect_addr,
// this preserves EINPROGRESS/EALREADY for the readiness state machine.
func connect_addr_raw[fd: i64, a: address::SocketAddr] return[i64] {
    mut buf: array[u8, 32];
    expr n = pack_addr[a, buf[..]];
    @unsafe {
        return calls::sys_connect[fd, bitcast[addr[buf[0]], i64], n];
    };
}

func listen_err[fd: i64, backlog: i64] return[i64!error::IOError] {
    return to_error[listen[fd, backlog]];
}

// accept into a typed peer (the address of the new connection)
func accept_addr[fd: i64, peer: noescape ptr[address::SocketAddr]] return[i64!error::IOError] {
    mut buf: array[u8, 128];
    mut len: i64 = 128;
    @unsafe {
        // accept4 closes the fork/exec race: every typed descriptor entering
        // SocketFd is close-on-exec from the instant the kernel creates it.
        expr rc = calls::sys_accept4[fd, bitcast[addr[buf[0]], i64], bitcast[addr[len], i64], consts::SOCK_CLOEXEC];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        match unpack_addr[buf, len] {
            Ok[a] => {
                set deref[peer] = a;
                return Ok[rc];
            },
            Err[e] => {
                calls::sys_close[rc];
                return Err[e];
            },
        };
    };
}

// the local (bound) address of a socket
func local_addr[fd: i64] return[address::SocketAddr!error::IOError] {
    mut buf: array[u8, 128];
    mut len: i64 = 128;
    @unsafe {
        expr rc = calls::sys_getsockname[fd, bitcast[addr[buf[0]], i64], bitcast[addr[len], i64]];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
    };
    return unpack_addr[buf, len];
}

// the peer address of a connected socket
func peer_addr[fd: i64] return[address::SocketAddr!error::IOError] {
    mut buf: array[u8, 128];
    mut len: i64 = 128;
    @unsafe {
        expr rc = calls::sys_getpeername[fd, bitcast[addr[buf[0]], i64], bitcast[addr[len], i64]];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
    };
    return unpack_addr[buf, len];
}

// sendto / recvfrom for datagram sockets
func send_to[fd: i64, buf: slice[u8], a: address::SocketAddr] return[i64!error::IOError] {
    mut sa: array[u8, 32];
    expr n = pack_addr[a, sa[..]];
    // A zero-length UDP datagram is still a datagram. Keep the pointer valid
    // for an empty slice: some Linux syscall paths reject NULL even at len 0.
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] {
            set data = bitcast[addr[buf[0]], i64];
        };
        return to_error[calls::sys_sendto[fd, data, buf.len as i64, 0, bitcast[addr[sa[0]], i64], n]];
    };
}

func recv_from[fd: i64, buf: mut slice[u8], peer: noescape ptr[address::SocketAddr]] return[i64!error::IOError] {
    mut sa: array[u8, 128];
    mut len: i64 = 128;
    // recvfrom with len=0 consumes an empty datagram (or ignores its payload)
    // and still returns its source. Keep the zero-length buffer pointer valid.
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] {
            set data = bitcast[addr[buf[0]], i64];
        };
        expr rc = calls::sys_recvfrom[fd, data, buf.len as i64, 0, bitcast[addr[sa[0]], i64], bitcast[addr[len], i64]];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        match unpack_addr[sa, len] {
            Ok[a] => {
                set deref[peer] = a;
                return Ok[rc];
            },
            Err[e] => { return Err[e]; },
        };
    };
}

// Receive from a connected datagram socket. Unlike std::fs::read, a
// zero-length receive must reach the kernel so it consumes one datagram.
func recv_connected[fd: i64, buf: mut slice[u8]] return[i64!error::IOError] {
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] {
            set data = bitcast[addr[buf[0]], i64];
        };
        return to_error[calls::sys_recvfrom[fd, data, buf.len as i64, 0, 0, 0]];
    };
}

// Send on a connected datagram socket; empty payloads are not elided.
func send_connected[fd: i64, buf: slice[u8]] return[i64!error::IOError] {
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] {
            set data = bitcast[addr[buf[0]], i64];
        };
        return to_error[calls::sys_sendto[fd, data, buf.len as i64, 0, 0, 0]];
    };
}

// Inspect the next stream/datagram payload without consuming it (MSG_PEEK).
func peek[fd: i64, buf: mut slice[u8]] return[i64!error::IOError] {
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] {
            set data = bitcast[addr[buf[0]], i64];
        };
        return to_error[calls::sys_recvfrom[fd, data, buf.len as i64, consts::MSG_PEEK, 0, 0]];
    };
}

// Datagram peek that also reports the source address, without consuming it.
func peek_from[fd: i64, buf: mut slice[u8], peer: noescape ptr[address::SocketAddr]] return[i64!error::IOError] {
    mut sa: array[u8, 128];
    mut len: i64  = 128;
    mut empty: u8 = 0;
    @unsafe {
        mut data: i64 = bitcast[addr[empty], i64];
        if[buf.len > 0] {
            set data = bitcast[addr[buf[0]], i64];
        };
        expr rc = calls::sys_recvfrom[
            fd,
            data,
            buf.len as i64,
            consts::MSG_PEEK,
            bitcast[addr[sa[0]], i64],
            bitcast[addr[len], i64],
        ];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        match unpack_addr[sa, len] {
            Ok[a] => {
                set deref[peer] = a;
                return Ok[rc];
            },
            Err[e] => { return Err[e]; },
        };
    };
}

// setsockopt for the on/off options (SO_REUSEADDR, SO_BROADCAST, TCP_NODELAY ...)
func set_bool_opt[fd: i64, level: i64, name: i64, on: bool] return[i64!error::IOError] {
    @unsafe {
        mut v: i32 = 0;
        if[on] {
            set v = 1;
        };
        return to_error[calls::sys_setsockopt[fd, level, name, bitcast[addr[v], i64], 4]];
    };
}

// setsockopt for int options (SO_RCVBUF, SO_SNDBUF, IP_TTL ...)
func set_int_opt[fd: i64, level: i64, name: i64, value: i64] return[i64!error::IOError] {
    @unsafe {
        mut v: i32 = value as i32;
        return to_error[calls::sys_setsockopt[fd, level, name, bitcast[addr[v], i64], 4]];
    };
}

// Read an integer socket option (Linux int + socklen_t ABI).
func get_int_opt[fd: i64, level: i64, name: i64] return[i64!error::IOError] {
    @unsafe {
        mut value: i32 = 0;
        mut len: i32   = 4;
        expr rc        = calls::sys_getsockopt[fd, level, name, bitcast[addr[value], i64], bitcast[addr[len], i64]];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        if[len != 4] {
            return Err[error::IOError.InvalidInput];
        };
        return Ok[value as i64];
    };
}

// Wait until a nonblocking socket can complete a connect. A monotonic
// deadline is retained across EINTR and spurious readiness notifications.
// Returns poll revents so the caller can distinguish error/hangup readiness.
func wait_writable[fd: i64, timeout_ms: i64] return[i64!error::IOError] {
    if[timeout_ms <= 0] {
        return Err[error::IOError.InvalidInput];
    };
    expr deadline = clock::clock[] + timeout_ms;
    limit {
        expr remaining = deadline - clock::clock[];
        if[remaining <= 0] {
            return Err[error::IOError.Timeout];
        };
        // Linux pollfd: int fd; short events; short revents. One i64 has the
        // exact eight-byte layout on all currently supported Linux targets.
        mut pfd: i64          = (fd & 4294967295) | (consts::POLLOUT << 32);
        mut ts: array[i64, 2] = [remaining / 1000, (remaining % 1000) * 1000000];
        @unsafe {
            expr rc = calls::sys_ppoll[bitcast[addr[pfd], i64], 1, bitcast[addr[ts[0]], i64], 0, 8];
            if[rc == 0 - errno::EINTR] {
                continue;
            };
            if[rc == 0] {
                return Err[error::IOError.Timeout];
            };
            if[rc < 0] {
                return Err[error::io_error[0 - rc]];
            };
        };
        expr revents = (pfd >> 48) & 65535;
        if[(revents & consts::POLLNVAL) != 0] {
            return Err[error::IOError.BadDescriptor];
        };
        if[(revents & (consts::POLLOUT | consts::POLLERR | consts::POLLHUP)) != 0] {
            return Ok[revents];
        };
        // A readiness result without a relevant bit is spurious. Recompute
        // the remaining time rather than extending the timeout.
    };
}

// Wait for a nonblocking listener to become readable. timeout_ms == 0 means
// no deadline. EINTR and spurious events retain the original deadline.
func wait_readable[fd: i64, timeout_ms: i64] return[i64!error::IOError] {
    if[timeout_ms < 0] { return Err[error::IOError.InvalidInput]; };
    expr deadline = clock::clock[] + timeout_ms;
    limit {
        mut remaining = 0;
        if[timeout_ms > 0] {
            set remaining = deadline - clock::clock[];
            if[remaining <= 0] { return Err[error::IOError.Timeout]; };
        };
        mut pfd: i64 = (fd & 4294967295) | (consts::POLLIN << 32);
        mut ts: array[i64, 2];
        mut tsp: i64 = 0;
        if[timeout_ms > 0] {
            set ts[0] = remaining / 1000;
            set ts[1] = (remaining % 1000) * 1000000;
            @unsafe { set tsp = bitcast[addr[ts[0]], i64]; };
        };
        @unsafe {
            expr rc = calls::sys_ppoll[bitcast[addr[pfd], i64], 1, tsp, 0, 8];
            if[rc == 0 - errno::EINTR] { continue; };
            if[rc == 0] { return Err[error::IOError.Timeout]; };
            if[rc < 0] { return Err[error::io_error[0 - rc]]; };
        };
        expr revents = (pfd >> 48) & 65535;
        if[(revents & consts::POLLNVAL) != 0] { return Err[error::IOError.BadDescriptor]; };
        if[(revents & (consts::POLLIN | consts::POLLERR | consts::POLLHUP)) != 0] {
            return Ok[revents];
        };
    };
}

// Set a socket timeout. Zero disables the timeout; negative values are
// rejected rather than being narrowed into a kernel timeval.
private func set_timeout[fd: i64, option: i64, ms: i64] return[i64!error::IOError] {
    if[ms < 0] {
        return Err[error::IOError.InvalidInput];
    };
    @unsafe {
        mut tv: array[i64, 2] = [ms / 1000, (ms % 1000) * 1000];
        return to_error[calls::sys_setsockopt[fd, consts::SOL_SOCKET, option, bitcast[addr[tv[0]], i64], 16]];
    };
}

// SO_RCVTIMEO: receive operations block for at most ms milliseconds.
func set_recv_timeout[fd: i64, ms: i64] return[i64!error::IOError] {
    return set_timeout[fd, consts::SO_RCVTIMEO, ms];
}

// SO_SNDTIMEO: send operations block for at most ms milliseconds.
func set_send_timeout[fd: i64, ms: i64] return[i64!error::IOError] {
    return set_timeout[fd, consts::SO_SNDTIMEO, ms];
}

// O_NONBLOCK on the descriptor (Rust's set_nonblocking)
func set_nonblocking[fd: i64, on: bool] return[i64!error::IOError] {
    expr fl = calls::sys_fcntl[fd, consts::F_GETFL, 0];
    if[fl < 0] {
        return Err[error::io_error[0 - fl]];
    };
    mut nf = fl;
    if[on] {
        set nf = fl | consts::O_NONBLOCK;
    } else {
        set nf = fl & (0 - 1 - consts::O_NONBLOCK);
    };
    return to_error[calls::sys_fcntl[fd, consts::F_SETFL, nf]];
}

// getsockopt for the on/off options; the inverse of set_bool_opt
func get_bool_opt[fd: i64, level: i64, name: i64] return[bool!error::IOError] {
    expr v = get_int_opt[fd, level, name]?;
    return Ok[v != 0];
}

// Read back SO_RCVTIMEO/SO_SNDTIMEO in milliseconds; 0 means no timeout.
private func get_timeout[fd: i64, option: i64] return[i64!error::IOError] {
    @unsafe {
        mut tv: array[i64, 2] = [0, 0];
        mut len: i32          = 16;
        expr rc = calls::sys_getsockopt[
            fd,
            consts::SOL_SOCKET,
            option,
            bitcast[addr[tv[0]], i64],
            bitcast[addr[len], i64],
        ];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        // qemu-user reports optlen 0 for these; never pass that off as "no timeout"
        if[len != 16] {
            return Err[error::IOError.Unsupported];
        };
        return Ok[tv[0] * 1000 + tv[1] / 1000];
    };
}

func recv_timeout[fd: i64] return[i64!error::IOError] {
    return get_timeout[fd, consts::SO_RCVTIMEO];
}

func send_timeout[fd: i64] return[i64!error::IOError] {
    return get_timeout[fd, consts::SO_SNDTIMEO];
}

// SO_ERROR: the pending socket error, cleared by the read (Rust's take_error).
// Ok[0] when there is none; otherwise Ok[errno].
func take_error[fd: i64] return[i64!error::IOError] {
    return get_int_opt[fd, consts::SOL_SOCKET, consts::SO_ERROR];
}

// SO_LINGER: seconds < 0 disables lingering, otherwise close blocks up to
// that many seconds for unsent data.
func set_linger[fd: i64, seconds: i64] return[i64!error::IOError] {
    @unsafe {
        mut lg: array[i32, 2] = [0, 0];
        if[seconds >= 0] {
            set lg[0] = 1;
            set lg[1] = seconds as i32;
        };
        return to_error[calls::sys_setsockopt[fd, consts::SOL_SOCKET, consts::SO_LINGER, bitcast[addr[lg[0]], i64], 8]];
    };
}

// -1 when lingering is off, else the linger time in seconds.
func linger[fd: i64] return[i64!error::IOError] {
    @unsafe {
        mut lg: array[i32, 2] = [0, 0];
        mut len: i32          = 8;
        expr rc = calls::sys_getsockopt[
            fd,
            consts::SOL_SOCKET,
            consts::SO_LINGER,
            bitcast[addr[lg[0]], i64],
            bitcast[addr[len], i64],
        ];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        if[lg[0] == 0] {
            return Ok[0 - 1];
        };
        return Ok[lg[1] as i64];
    };
}

// IP_ADD_MEMBERSHIP / IP_DROP_MEMBERSHIP with struct ip_mreq
// { in_addr multiaddr; in_addr interface; } — both in network byte order.
func ipv4_membership[
    fd: i64,
    name: i64,
    group: address::Ipv4Addr,
    iface: address::Ipv4Addr,
] return[i64!error::IOError] {
    @unsafe {
        mut m: array[u8, 8] = [
            group.octets[0],
            group.octets[1],
            group.octets[2],
            group.octets[3],
            iface.octets[0],
            iface.octets[1],
            iface.octets[2],
            iface.octets[3],
        ];
        return to_error[calls::sys_setsockopt[fd, consts::IPPROTO_IP, name, bitcast[addr[m[0]], i64], 8]];
    };
}

// IPV6_ADD_MEMBERSHIP / IPV6_DROP_MEMBERSHIP with struct ipv6_mreq
// { in6_addr multiaddr; unsigned ifindex; } — 0 lets the kernel choose.
func ipv6_membership[fd: i64, name: i64, group: address::Ipv6Addr, ifindex: i64] return[i64!error::IOError] {
    @unsafe {
        mut m: array[u8, 20];
        over[i = 0 until 8] {
            set m[i * 2]     = ((group.segments[i] >> 8) & 255) as u8;
            set m[i * 2 + 1] = (group.segments[i] & 255) as u8;
        };
        mut idx: u32 = ifindex as u32;
        over[i = 0 until 4] {
            // host byte order (little-endian on every supported target)
            set m[16 + i] = ((idx >> ((i as u32) * 8)) & 255) as u8;
        };
        return to_error[calls::sys_setsockopt[fd, consts::IPPROTO_IPV6, name, bitcast[addr[m[0]], i64], 20]];
    };
}

// The host name (uname nodename) into buf; returns its length, as Rust's
// std::net::hostname. InvalidInput when buf is too small.
func hostname_write[buf: mut slice[u8]] return[i64!error::IOError] {
    @unsafe {
        // struct utsname: six 65-byte fields; nodename is the second
        mut u: array[u8, 390];
        expr rc = calls::sys_uname[bitcast[addr[u[0]], i64]];
        if[rc < 0] {
            return Err[error::io_error[0 - rc]];
        };
        mut n: i64 = 0;
        limit[n < 64 && u[65 + n] != 0] {
            set n += 1;
        };
        if[n > (buf.len as i64)] {
            return Err[error::IOError.InvalidInput];
        };
        over[i = 0 until n] {
            set buf[i] = u[65 + i];
        };
        return Ok[n];
    };
}
