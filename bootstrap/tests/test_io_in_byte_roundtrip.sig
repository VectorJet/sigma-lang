// stdin: Z
// expect-out-raw: via_var:Z\nvia_bkt:Z\n

use[std.io];

declare func[main]() return[void] {
    // Read a single byte via variadic io.in
    expr[b] = 0;
    op io.in[byte, addr[b]];

    // Output the byte via variadic io.out (both str and byte)
    op io.out[str, "via_var:", byte, b, str, "\n"];

    // Output the byte via two-bracket io.out
    op io.out[str, "via_bkt:", byte, b, str, "\n"];
}
