// Packed stores and bitfields (book 5.2, 14.1, 26.5): store[packed] and
// #[packed] remove inter-field padding; store[bitfield] fields occupy exact
// bit widths over one backing integer.
// expect-out: 1 9 9 2
// expect-out: 13 1 0 5
// expect-out: 34 9 45
// expect-out: 31 100 -5 3
use[std::io];

store[bitfield] Header {
    mut version: u4;
    mut readable: bit;
    mut writable: bit;
    mut executable: bit;
    mut reserved: bit;
}

#[packed]
store Attr {
    a: u8;
    b: u64;
}

store[packed] Word {
    a: u8;
    b: u64;
}

store[bitfield] Mixed {
    mut a: u5;
    mut b: u7;
    mut c: i8;
}

func main[] {
    io::print[sizeof(Header), " ", sizeof(Attr), " ", sizeof(Word), " ", sizeof(Header) * 2, "\n"];

    expr h: Header;
    set h.version = 13;
    set h.writable = 1;
    io::print[h.version, " ", h.writable, " ", h.readable, " "];
    expr w = Word[a = 5, b = 9];
    io::print[w.a, "\n"];

    // b sits at byte 1, and the bitfield is one byte: version 13 (bits
    // 0..3) with writable set (bit 5) is 45.
    expr p = Attr[a = 17, b = 34];
    expr pbytes = addr[p] as ptr[u8];
    io::print[pbytes[1], " ", sizeof(Attr), " "];
    expr hbytes = addr[h] as ptr[u8];
    io::print[hbytes[0], "\n"];

    // widths that cross byte boundaries, and a signed field (5 + 7 + 8 =
    // 20 bits, three bytes)
    expr m: Mixed;
    set m.a = 31;
    set m.b = 100;
    set m.c = 0 - 5;
    io::print[m.a, " ", m.b, " ", m.c, " ", sizeof(Mixed), "\n"];
}
