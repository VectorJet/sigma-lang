// std/net (book 25.5.9): a TCP connection over the loopback interface in
// one thread: listen, connect (completed by the kernel's backlog), accept,
// write, read.
// expect-out: got ping
use[std::io];
use[std::net];
func run[] return[i64] {
    expr port = 47013;
    expr srv = net::socket[net::AF_INET, net::SOCK_STREAM, 0];
    if[srv < 0] {
        return 1;
    };
    net::reuse_addr[srv];
    mut sa = net::ipv4[127, 0, 0, 1, port];
    if[net::bind[srv, sa] < 0] {
        return 2;
    };
    if[net::listen[srv, 4] < 0] {
        return 3;
    };
    expr cli = net::socket[net::AF_INET, net::SOCK_STREAM, 0];
    if[net::connect[cli, sa] < 0] {
        return 4;
    };
    mut peer = net::ipv4[0, 0, 0, 0, 0];
    expr conn = net::accept_from[srv, addr[peer]];
    if[conn < 0] {
        return 5;
    };
    expr msg = "ping";
    net::write[cli, msg as slice[u8]];
    mut buf: array[u8, 16];
    expr n = net::read[conn, buf[..]];
    io::print["got ", buf[0..n - 1] as str, "\n"];
    net::close[conn];
    net::close[cli];
    net::close[srv];
    return 0;
}
func main[] return[i64] {
    return run[];
}
