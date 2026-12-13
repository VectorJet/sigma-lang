// An isolated function wraps raw memory behind a safe signature with an
// unsafe block and stays isolated, so it can run on a spawned thread
// (book 5.13, 5.15, 17.9.1).
// flags: -C internals
// expect-out: 7 7
use[std::io];
use[std::thread];
use[std::core::bytes];
isolated func fill7[buf: mut slice[u8]] {
    if[buf.len > 0] {
        @unsafe {
            bytes::fill[bitcast[addr[buf[0]], i64], 7, buf.len as i64];
        };
    };
}
func main[] {
    mut a: array[u8, 4];
    fill7[a[..]];
    expr t = thread::spawn[closure[][] { mut c: array[u8, 4]; fill7[c[..]]; }];
    thread::join[t];
    io::print[a[0], " ", a[3], "\n"];
}
