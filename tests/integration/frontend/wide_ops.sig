// Wide integers (book 2.2.5, 30.10) at 65..1024 bits, signed and unsigned:
// +% -% *% & | ^^ ~, shifts by constants (the unrolled limb code sigil emits
// up to 16 limbs) and by variables, compares, checked + and *, and a
// product at 2048 bits (the out-of-line helpers). The hashes were checked
// equal with SIGIL_WIDE_NOINLINE=1 (helpers only) on arm64, amd64, rv64.
// expect-out: u[65] 6251931775479638833
// expect-out: u[130] -1524824407616687551
// expect-out: u[192] -505364604116441708
// expect-out: u[255] 6070160511533367126
// expect-out: u[256] -1774961782893474169
// expect-out: u[320] 4888659197459234645
// expect-out: u[512] -7900370828055883394
// expect-out: u[1000] -3997307389325210942
// expect-out: u[1024] 6710934093166747586
// expect-out: i[200] -8679972251577297776
// expect-out: i[512] -2254581068630394389
// expect-out: i[1024] 8037134503732124066
use[std::io];

mut seed: u64 = 88172645463325252;
func rnd[] return[u64] {
    set seed = seed ^^ (seed << 13);
    set seed = seed ^^ (seed >> 7);
    set seed = seed ^^ (seed << 17);
    return seed;
}

func mk_u65[] return[u[65]] {
    mut v: u[65] = 0;
    expr k = rnd[] % 3;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[65]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 65) as u[65]); };
    return v;
}
func h_u65[v: u[65]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 2] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u65[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u65[];
        expr b = mk_u65[];
        set acc = acc +% h_u65[a +% b] +% 3 *% h_u65[a -% b] +% 5 *% h_u65[a *% b];
        set acc = acc +% h_u65[a & b] +% h_u65[a | b] +% h_u65[a ^^ b] +% h_u65[~a];
        set acc = acc +% h_u65[a << 1] +% h_u65[a >> 1] +% h_u65[a >> 63] +% h_u65[a >> 64] +% h_u65[a >> 65];
        set acc = acc +% h_u65[a << 64] +% h_u65[a << 127] +% h_u65[a >> 64] +% h_u65[a << 64];
        expr s = (rnd[] % 65) as u[65];
        set acc = acc +% h_u65[a >> s] +% h_u65[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 32;
        expr hb = b >> 33;
        set acc = acc +% h_u65[ha * hb] +% h_u65[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[65] ", acc as[truncate, i64], "\n"];
}

func mk_u130[] return[u[130]] {
    mut v: u[130] = 0;
    expr k = rnd[] % 4;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[130]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 130) as u[130]); };
    return v;
}
func h_u130[v: u[130]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 3] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u130[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u130[];
        expr b = mk_u130[];
        set acc = acc +% h_u130[a +% b] +% 3 *% h_u130[a -% b] +% 5 *% h_u130[a *% b];
        set acc = acc +% h_u130[a & b] +% h_u130[a | b] +% h_u130[a ^^ b] +% h_u130[~a];
        set acc = acc +% h_u130[a << 1] +% h_u130[a >> 1] +% h_u130[a >> 63] +% h_u130[a >> 64] +% h_u130[a >> 65];
        set acc = acc +% h_u130[a << 64] +% h_u130[a << 127] +% h_u130[a >> 129] +% h_u130[a << 129];
        expr s = (rnd[] % 130) as u[130];
        set acc = acc +% h_u130[a >> s] +% h_u130[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 65;
        expr hb = b >> 66;
        set acc = acc +% h_u130[ha * hb] +% h_u130[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[130] ", acc as[truncate, i64], "\n"];
}

func mk_u192[] return[u[192]] {
    mut v: u[192] = 0;
    expr k = rnd[] % 4;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[192]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 192) as u[192]); };
    return v;
}
func h_u192[v: u[192]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 3] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u192[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u192[];
        expr b = mk_u192[];
        set acc = acc +% h_u192[a +% b] +% 3 *% h_u192[a -% b] +% 5 *% h_u192[a *% b];
        set acc = acc +% h_u192[a & b] +% h_u192[a | b] +% h_u192[a ^^ b] +% h_u192[~a];
        set acc = acc +% h_u192[a << 1] +% h_u192[a >> 1] +% h_u192[a >> 63] +% h_u192[a >> 64] +% h_u192[a >> 65];
        set acc = acc +% h_u192[a << 64] +% h_u192[a << 127] +% h_u192[a >> 191] +% h_u192[a << 191];
        expr s = (rnd[] % 192) as u[192];
        set acc = acc +% h_u192[a >> s] +% h_u192[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 96;
        expr hb = b >> 97;
        set acc = acc +% h_u192[ha * hb] +% h_u192[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[192] ", acc as[truncate, i64], "\n"];
}

func mk_u255[] return[u[255]] {
    mut v: u[255] = 0;
    expr k = rnd[] % 5;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[255]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 255) as u[255]); };
    return v;
}
func h_u255[v: u[255]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 4] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u255[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u255[];
        expr b = mk_u255[];
        set acc = acc +% h_u255[a +% b] +% 3 *% h_u255[a -% b] +% 5 *% h_u255[a *% b];
        set acc = acc +% h_u255[a & b] +% h_u255[a | b] +% h_u255[a ^^ b] +% h_u255[~a];
        set acc = acc +% h_u255[a << 1] +% h_u255[a >> 1] +% h_u255[a >> 63] +% h_u255[a >> 64] +% h_u255[a >> 65];
        set acc = acc +% h_u255[a << 64] +% h_u255[a << 127] +% h_u255[a >> 254] +% h_u255[a << 254];
        expr s = (rnd[] % 255) as u[255];
        set acc = acc +% h_u255[a >> s] +% h_u255[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 127;
        expr hb = b >> 128;
        set acc = acc +% h_u255[ha * hb] +% h_u255[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[255] ", acc as[truncate, i64], "\n"];
}

func mk_u256[] return[u[256]] {
    mut v: u[256] = 0;
    expr k = rnd[] % 5;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[256]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 256) as u[256]); };
    return v;
}
func h_u256[v: u[256]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 4] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u256[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u256[];
        expr b = mk_u256[];
        set acc = acc +% h_u256[a +% b] +% 3 *% h_u256[a -% b] +% 5 *% h_u256[a *% b];
        set acc = acc +% h_u256[a & b] +% h_u256[a | b] +% h_u256[a ^^ b] +% h_u256[~a];
        set acc = acc +% h_u256[a << 1] +% h_u256[a >> 1] +% h_u256[a >> 63] +% h_u256[a >> 64] +% h_u256[a >> 65];
        set acc = acc +% h_u256[a << 64] +% h_u256[a << 127] +% h_u256[a >> 255] +% h_u256[a << 255];
        expr s = (rnd[] % 256) as u[256];
        set acc = acc +% h_u256[a >> s] +% h_u256[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 128;
        expr hb = b >> 129;
        set acc = acc +% h_u256[ha * hb] +% h_u256[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[256] ", acc as[truncate, i64], "\n"];
}

func mk_u320[] return[u[320]] {
    mut v: u[320] = 0;
    expr k = rnd[] % 6;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[320]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 320) as u[320]); };
    return v;
}
func h_u320[v: u[320]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 5] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u320[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u320[];
        expr b = mk_u320[];
        set acc = acc +% h_u320[a +% b] +% 3 *% h_u320[a -% b] +% 5 *% h_u320[a *% b];
        set acc = acc +% h_u320[a & b] +% h_u320[a | b] +% h_u320[a ^^ b] +% h_u320[~a];
        set acc = acc +% h_u320[a << 1] +% h_u320[a >> 1] +% h_u320[a >> 63] +% h_u320[a >> 64] +% h_u320[a >> 65];
        set acc = acc +% h_u320[a << 64] +% h_u320[a << 127] +% h_u320[a >> 319] +% h_u320[a << 319];
        expr s = (rnd[] % 320) as u[320];
        set acc = acc +% h_u320[a >> s] +% h_u320[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 160;
        expr hb = b >> 161;
        set acc = acc +% h_u320[ha * hb] +% h_u320[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[320] ", acc as[truncate, i64], "\n"];
}

func mk_u512[] return[u[512]] {
    mut v: u[512] = 0;
    expr k = rnd[] % 9;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[512]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 512) as u[512]); };
    return v;
}
func h_u512[v: u[512]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 8] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u512[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u512[];
        expr b = mk_u512[];
        set acc = acc +% h_u512[a +% b] +% 3 *% h_u512[a -% b] +% 5 *% h_u512[a *% b];
        set acc = acc +% h_u512[a & b] +% h_u512[a | b] +% h_u512[a ^^ b] +% h_u512[~a];
        set acc = acc +% h_u512[a << 1] +% h_u512[a >> 1] +% h_u512[a >> 63] +% h_u512[a >> 64] +% h_u512[a >> 65];
        set acc = acc +% h_u512[a << 64] +% h_u512[a << 127] +% h_u512[a >> 511] +% h_u512[a << 511];
        expr s = (rnd[] % 512) as u[512];
        set acc = acc +% h_u512[a >> s] +% h_u512[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 256;
        expr hb = b >> 257;
        set acc = acc +% h_u512[ha * hb] +% h_u512[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[512] ", acc as[truncate, i64], "\n"];
}

func mk_u1000[] return[u[1000]] {
    mut v: u[1000] = 0;
    expr k = rnd[] % 17;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[1000]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 1000) as u[1000]); };
    return v;
}
func h_u1000[v: u[1000]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 16] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u1000[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u1000[];
        expr b = mk_u1000[];
        set acc = acc +% h_u1000[a +% b] +% 3 *% h_u1000[a -% b] +% 5 *% h_u1000[a *% b];
        set acc = acc +% h_u1000[a & b] +% h_u1000[a | b] +% h_u1000[a ^^ b] +% h_u1000[~a];
        set acc = acc +% h_u1000[a << 1] +% h_u1000[a >> 1] +% h_u1000[a >> 63] +% h_u1000[a >> 64] +% h_u1000[a >> 65];
        set acc = acc +% h_u1000[a << 64] +% h_u1000[a << 127] +% h_u1000[a >> 999] +% h_u1000[a << 999];
        expr s = (rnd[] % 1000) as u[1000];
        set acc = acc +% h_u1000[a >> s] +% h_u1000[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 500;
        expr hb = b >> 501;
        set acc = acc +% h_u1000[ha * hb] +% h_u1000[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[1000] ", acc as[truncate, i64], "\n"];
}

func mk_u1024[] return[u[1024]] {
    mut v: u[1024] = 0;
    expr k = rnd[] % 17;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as u[1024]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 1024) as u[1024]); };
    return v;
}
func h_u1024[v: u[1024]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 16] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_u1024[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_u1024[];
        expr b = mk_u1024[];
        set acc = acc +% h_u1024[a +% b] +% 3 *% h_u1024[a -% b] +% 5 *% h_u1024[a *% b];
        set acc = acc +% h_u1024[a & b] +% h_u1024[a | b] +% h_u1024[a ^^ b] +% h_u1024[~a];
        set acc = acc +% h_u1024[a << 1] +% h_u1024[a >> 1] +% h_u1024[a >> 63] +% h_u1024[a >> 64] +% h_u1024[a >> 65];
        set acc = acc +% h_u1024[a << 64] +% h_u1024[a << 127] +% h_u1024[a >> 1023] +% h_u1024[a << 1023];
        expr s = (rnd[] % 1024) as u[1024];
        set acc = acc +% h_u1024[a >> s] +% h_u1024[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 512;
        expr hb = b >> 513;
        set acc = acc +% h_u1024[ha * hb] +% h_u1024[(a >> 2) + (b >> 2)];
        set acc = acc +% ((ha as u[2048] * (b as u[2048])) % 1000000007) as u64;
    };
    io::print["u[1024] ", acc as[truncate, i64], "\n"];
}

func mk_i200[] return[i[200]] {
    mut v: i[200] = 0;
    expr k = rnd[] % 5;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as i[200]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 200) as i[200]); };
    return v;
}
func h_i200[v: i[200]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 4] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_i200[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_i200[];
        expr b = mk_i200[];
        set acc = acc +% h_i200[a +% b] +% 3 *% h_i200[a -% b] +% 5 *% h_i200[a *% b];
        set acc = acc +% h_i200[a & b] +% h_i200[a | b] +% h_i200[a ^^ b] +% h_i200[~a];
        set acc = acc +% h_i200[a << 1] +% h_i200[a >> 1] +% h_i200[a >> 63] +% h_i200[a >> 64] +% h_i200[a >> 65];
        set acc = acc +% h_i200[a << 64] +% h_i200[a << 127] +% h_i200[a >> 199] +% h_i200[a << 199];
        expr s = (rnd[] % 200) as i[200];
        set acc = acc +% h_i200[a >> s] +% h_i200[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 100;
        expr hb = b >> 101;
        set acc = acc +% h_i200[ha * hb] +% h_i200[(a >> 2) + (b >> 2)];
        // negative for some: its low 64 bits
        set acc = acc +% ((ha as i[2049] * (b as i[2049])) % 1000000007) as[truncate, u64];
    };
    io::print["i[200] ", acc as[truncate, i64], "\n"];
}

func mk_i512[] return[i[512]] {
    mut v: i[512] = 0;
    expr k = rnd[] % 9;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as i[512]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 512) as i[512]); };
    return v;
}
func h_i512[v: i[512]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 8] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_i512[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_i512[];
        expr b = mk_i512[];
        set acc = acc +% h_i512[a +% b] +% 3 *% h_i512[a -% b] +% 5 *% h_i512[a *% b];
        set acc = acc +% h_i512[a & b] +% h_i512[a | b] +% h_i512[a ^^ b] +% h_i512[~a];
        set acc = acc +% h_i512[a << 1] +% h_i512[a >> 1] +% h_i512[a >> 63] +% h_i512[a >> 64] +% h_i512[a >> 65];
        set acc = acc +% h_i512[a << 64] +% h_i512[a << 127] +% h_i512[a >> 511] +% h_i512[a << 511];
        expr s = (rnd[] % 512) as i[512];
        set acc = acc +% h_i512[a >> s] +% h_i512[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 256;
        expr hb = b >> 257;
        set acc = acc +% h_i512[ha * hb] +% h_i512[(a >> 2) + (b >> 2)];
        // negative for some: its low 64 bits
        set acc = acc +% ((ha as i[2049] * (b as i[2049])) % 1000000007) as[truncate, u64];
    };
    io::print["i[512] ", acc as[truncate, i64], "\n"];
}

func mk_i1024[] return[i[1024]] {
    mut v: i[1024] = 0;
    expr k = rnd[] % 17;
    over[i = 0 until k] {
        set v = v << 64;
        set v = v ^^ (rnd[] as i[1024]);
    };
    if[rnd[] % 3 == 0] { set v = v >> ((rnd[] % 1024) as i[1024]); };
    return v;
}
func h_i1024[v: i[1024]] return[u64] {
    mut h: u64 = 1469598103934665603;
    mut x = v;
    over[i = 0 until 16] {
        set h = (h ^^ ((x & 18446744073709551615) as u64)) *% 1099511628211;
        set x = x >> 64;
    };
    return h;
}
func run_i1024[] {
    mut acc: u64 = 0;
    over[it = 0 until 400] {
        expr a = mk_i1024[];
        expr b = mk_i1024[];
        set acc = acc +% h_i1024[a +% b] +% 3 *% h_i1024[a -% b] +% 5 *% h_i1024[a *% b];
        set acc = acc +% h_i1024[a & b] +% h_i1024[a | b] +% h_i1024[a ^^ b] +% h_i1024[~a];
        set acc = acc +% h_i1024[a << 1] +% h_i1024[a >> 1] +% h_i1024[a >> 63] +% h_i1024[a >> 64] +% h_i1024[a >> 65];
        set acc = acc +% h_i1024[a << 64] +% h_i1024[a << 127] +% h_i1024[a >> 1023] +% h_i1024[a << 1023];
        expr s = (rnd[] % 1024) as i[1024];
        set acc = acc +% h_i1024[a >> s] +% h_i1024[a << s];
        if[a < b] { set acc = acc +% 7; };
        if[a == b] { set acc = acc +% 11; };
        if[a >= b] { set acc = acc +% 13; };
        // checked ops: compare with the wrapping forms when they do not trap
        expr ha = a >> 512;
        expr hb = b >> 513;
        set acc = acc +% h_i1024[ha * hb] +% h_i1024[(a >> 2) + (b >> 2)];
        // negative for some: its low 64 bits
        set acc = acc +% ((ha as i[2049] * (b as i[2049])) % 1000000007) as[truncate, u64];
    };
    io::print["i[1024] ", acc as[truncate, i64], "\n"];
}

func main[] {
    run_u65[];
    run_u130[];
    run_u192[];
    run_u255[];
    run_u256[];
    run_u320[];
    run_u512[];
    run_u1000[];
    run_u1024[];
    run_i200[];
    run_i512[];
    run_i1024[];
}
