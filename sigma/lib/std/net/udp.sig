/*
 * std/net/udp — UDP sockets, after Rust's std::net::UdpSocket, built on
 * net/socket and fs/file.
 *
 *   mut a = net::socket_addr_parse["127.0.0.1:9000"]?;
 *   mut s = net::udp_bind[a]?;
 *   expr n = s.send_to["hi" as slice[u8], a]?;
 *
 * send/recv work after connect; send_to/recv_from carry an address per
 * datagram. close consumes the socket.
 */

mode[functional];

use[std::platform::linux::consts];
use[std::fs::file];
use[std::fs::error];
use[std::net::address];
use[std::net::socket];
use[std::io::concurrency];
use[std::net::async];

func udp_domain[a: address::SocketAddr] return[i64] {
    if[address::socket_addr_is_v4[a]] {
        return consts::AF_INET;
    };
    return consts::AF_INET6;
}

// bind a datagram socket; 0.0.0.0:0 asks the kernel for a port
func udp_bind[a: address::SocketAddr] return[own UdpSocket!error::IOError] {
    expr fd = socket::open[udp_domain[a], consts::SOCK_DGRAM | consts::SOCK_CLOEXEC, 0]?;
    match socket::bind_addr[fd, a] {
        Ok[n] => { return Ok[UdpSocket[socket = socket::descriptor_new[fd, udp_domain[a], consts::SOCK_DGRAM]?]]; },
        Err[e] => {
            file::close[fd];
            return Err[e];
        },
    };
}

store UdpSocket {
    private socket: socket::SocketFd;

    // one datagram, optionally with its source address
    op recv_from[
        self: UdpSocket,
        buf: mut slice[u8],
        peer: noescape ptr[address::SocketAddr],
    ] return[i64!error::IOError] {
        return socket::recv_from[self.socket.raw_fd[], buf, peer];
    }

    // Inspect the next datagram and its source without consuming it.
    op peek_from[
        self: UdpSocket,
        buf: mut slice[u8],
        peer: noescape ptr[address::SocketAddr],
    ] return[i64!error::IOError] {
        return socket::peek_from[self.socket.raw_fd[], buf, peer];
    }

    /*
     * ---- runtime-backed datagrams ----
     *
     * recv/send through rt with an absolute monotonic deadline (0: none).
     * Per-call MSG_DONTWAIT: the descriptor's O_NONBLOCK flag is untouched,
     * EAGAIN after a spurious or stolen readiness event retries against the
     * same deadline, and a zero-length datagram is Ok[0], never EOF. A lease
     * pins the socket, so closing the final owner cancels pending waits
     * (IOError.Canceled) and the fd number cannot be reused underneath them.
     */
    op recv_from_deadline[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        peer: noescape ptr[address::SocketAddr],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::recv_dgram[rt, lease, buf, peer, true, 0, deadline_ns];
        lease.close[];
        return result;
    }

    op peek_from_deadline[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        peer: noescape ptr[address::SocketAddr],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::recv_dgram[rt, lease, buf, peer, true, consts::MSG_PEEK, deadline_ns];
        lease.close[];
        return result;
    }

    op recv_deadline[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut unused  = address::socket_addr_unspecified[];
        mut lease   = self.socket.lease[]?;
        expr result = async::recv_dgram[rt, lease, buf, addr[unused], false, 0, deadline_ns];
        lease.close[];
        return result;
    }

    op send_to_deadline[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        a: address::SocketAddr,
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::send_dgram[rt, lease, buf, a, true, deadline_ns];
        lease.close[];
        return result;
    }

    op send_deadline[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        mut lease   = self.socket.lease[]?;
        expr result = async::send_dgram[rt, lease, buf, address::socket_addr_unspecified[], false, deadline_ns];
        lease.close[];
        return result;
    }

    // No-deadline forms (a cancel request gives Canceled).
    op recv_from_on[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
        peer: noescape ptr[address::SocketAddr],
    ] return[i64!error::IOError] {
        return self.recv_from_deadline[rt, buf, peer, 0];
    }

    op send_to_on[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: slice[u8],
        a: address::SocketAddr,
    ] return[i64!error::IOError] {
        return self.send_to_deadline[rt, buf, a, 0];
    }

    op recv_on[
        self: UdpSocket,
        rt: noescape concurrency::runtime,
        buf: mut slice[u8],
    ] return[i64!error::IOError] {
        return self.recv_deadline[rt, buf, 0];
    }

    op send_on[self: UdpSocket, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return self.send_deadline[rt, buf, 0];
    }

    // one datagram to a; the bytes sent
    op send_to[self: UdpSocket, buf: slice[u8], a: address::SocketAddr] return[i64!error::IOError] {
        return socket::send_to[self.socket.raw_fd[], buf, a];
    }

    // one datagram on a connected socket
    op recv[self: UdpSocket, buf: mut slice[u8]] return[i64!error::IOError] {
        return socket::recv_connected[self.socket.raw_fd[], buf];
    }

    op send[self: UdpSocket, buf: slice[u8]] return[i64!error::IOError] {
        return socket::send_connected[self.socket.raw_fd[], buf];
    }

    // Inspect the next connected datagram without consuming it.
    op peek[self: UdpSocket, buf: mut slice[u8]] return[i64!error::IOError] {
        return socket::peek[self.socket.raw_fd[], buf];
    }

    // set the default destination for send / recv
    op connect[self: UdpSocket, a: address::SocketAddr] return[i64!error::IOError] {
        return socket::connect_addr[self.socket.raw_fd[], a];
    }

    op local_addr[self: UdpSocket] return[address::SocketAddr!error::IOError] {
        return socket::local_addr[self.socket.raw_fd[]];
    }

    op peer_addr[self: UdpSocket] return[address::SocketAddr!error::IOError] {
        return socket::peer_addr[self.socket.raw_fd[]];
    }

    op set_broadcast[self: UdpSocket, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::SOL_SOCKET, consts::SO_BROADCAST, on];
    }

    op set_ttl[self: UdpSocket, ttl: i64] return[i64!error::IOError] {
        if[self.socket.domain[] == consts::AF_INET] {
            return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_TTL, ttl];
        };
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS, ttl];
    }

    op set_nonblocking[self: UdpSocket, on: bool] return[i64!error::IOError] {
        return self.socket.set_nonblocking[on];
    }

    // Milliseconds; zero clears the corresponding timeout.
    op set_read_timeout[self: UdpSocket, ms: i64] return[i64!error::IOError] {
        return socket::set_recv_timeout[self.socket.raw_fd[], ms];
    }

    op set_write_timeout[self: UdpSocket, ms: i64] return[i64!error::IOError] {
        return socket::set_send_timeout[self.socket.raw_fd[], ms];
    }

    // Duplicate the descriptor; both handles refer to the same UDP socket.
    op try_clone[self: UdpSocket] return[own UdpSocket!error::IOError] {
        expr duplicate = self.socket.try_clone[]?;
        return Ok[UdpSocket[socket = duplicate]];
    }

    // IPV6_UNICAST_HOPS (Rust's set_hop_limit_v6 / hop_limit_v6)
    op set_hop_limit_v6[self: UdpSocket, hops: i64] return[i64!error::IOError] {
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS, hops];
    }

    op hop_limit_v6[self: UdpSocket] return[i64!error::IOError] {
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS];
    }

    op ttl[self: UdpSocket] return[i64!error::IOError] {
        if[self.socket.domain[] == consts::AF_INET] {
            return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_TTL];
        };
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_UNICAST_HOPS];
    }

    // the pending SO_ERROR (cleared by this read); Ok[0] when there is none
    op take_error[self: UdpSocket] return[i64!error::IOError] {
        return socket::take_error[self.socket.raw_fd[]];
    }

    // the current timeouts in milliseconds; 0 means none
    op read_timeout[self: UdpSocket] return[i64!error::IOError] {
        return socket::recv_timeout[self.socket.raw_fd[]];
    }

    op write_timeout[self: UdpSocket] return[i64!error::IOError] {
        return socket::send_timeout[self.socket.raw_fd[]];
    }

    op broadcast[self: UdpSocket] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::SOL_SOCKET, consts::SO_BROADCAST];
    }

    // ---- multicast ----

    // join group on the interface with address iface (0.0.0.0: any)
    op join_multicast_v4[
        self: UdpSocket,
        group: address::Ipv4Addr,
        iface: address::Ipv4Addr,
    ] return[i64!error::IOError] {
        return socket::ipv4_membership[self.socket.raw_fd[], consts::IP_ADD_MEMBERSHIP, group, iface];
    }

    op leave_multicast_v4[
        self: UdpSocket,
        group: address::Ipv4Addr,
        iface: address::Ipv4Addr,
    ] return[i64!error::IOError] {
        return socket::ipv4_membership[self.socket.raw_fd[], consts::IP_DROP_MEMBERSHIP, group, iface];
    }

    // join group on interface index ifindex (0: any)
    op join_multicast_v6[self: UdpSocket, group: address::Ipv6Addr, ifindex: i64] return[i64!error::IOError] {
        return socket::ipv6_membership[self.socket.raw_fd[], consts::IPV6_ADD_MEMBERSHIP, group, ifindex];
    }

    op leave_multicast_v6[self: UdpSocket, group: address::Ipv6Addr, ifindex: i64] return[i64!error::IOError] {
        return socket::ipv6_membership[self.socket.raw_fd[], consts::IPV6_DROP_MEMBERSHIP, group, ifindex];
    }

    op set_multicast_loop_v4[self: UdpSocket, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_MULTICAST_LOOP, on];
    }

    op multicast_loop_v4[self: UdpSocket] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_MULTICAST_LOOP];
    }

    op set_multicast_ttl_v4[self: UdpSocket, ttl: i64] return[i64!error::IOError] {
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_MULTICAST_TTL, ttl];
    }

    op multicast_ttl_v4[self: UdpSocket] return[i64!error::IOError] {
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IP, consts::IP_MULTICAST_TTL];
    }

    op set_multicast_hop_limit_v6[self: UdpSocket, hops: i64] return[i64!error::IOError] {
        return socket::set_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_MULTICAST_HOPS, hops];
    }

    op multicast_hop_limit_v6[self: UdpSocket] return[i64!error::IOError] {
        return socket::get_int_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_MULTICAST_HOPS];
    }

    op set_only_v6[self: UdpSocket, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_V6ONLY, on];
    }

    op only_v6[self: UdpSocket] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_V6ONLY];
    }

    op set_multicast_loop_v6[self: UdpSocket, on: bool] return[i64!error::IOError] {
        return socket::set_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_MULTICAST_LOOP, on];
    }

    op multicast_loop_v6[self: UdpSocket] return[bool!error::IOError] {
        return socket::get_bool_opt[self.socket.raw_fd[], consts::IPPROTO_IPV6, consts::IPV6_MULTICAST_LOOP];
    }

    op close[self: own UdpSocket] {
        self.socket.close[];
    }
}
