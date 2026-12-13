// The lints of the memory, performance and new correctness checks, every one
// at warn (pedantic included).
// nit-args: --nit-level all=warn --nit-level magic-number=allow --nit-level missing-docs=allow
// expect: N017 39
// expect: N018 40
// expect: N019 47
// expect: N020 54
// expect: N021 50
// expect: N022 46
// expect: N023 64
// expect: N024 59
// expect: N025 87
// expect: N026 71
// expect: N027 73
// expect: N028 41
// expect: N029 48
// expect: N029 58
// expect: N029 64
// expect: N029 73
// expect: N030 64
// expect: N030 94
// expect: N031 25
// expect: N031 26
use[std::io];
use[equal, trim from std::core::strings];
use[std::core::bytes];
foreign "sigcc" {
    func close[fd: i64] return[i64];
    func strlen[s: i64] return[i64];
    func read[fd: i64, buf: noescape ptr[u8], n: i64] return[i64];
    func malloc[n: i64] return[i64];
}

store big {
    a: array[i64, 16];
}

func flags[n: i64, x: u32] return[bool] {
    expr mask = 1 << n - 1;
    mut m: u32 = x << 40;
    return (m as u32) as u32 == 0 && mask == 1;
}

func ffi[fd: i64, p: noescape ptr[u8]] return[i64] {
    mut buf: array[u8, 64];
    close[fd];
    expr n = read[fd, addr[buf[0]], 128];
    expr k = strlen[n];
    if[n > 0] {
        expr p = k;
        return p;
    };
    return n;
    io::print["never\n"];
}

func leak[] return[i64] {
    expr q = malloc[64];
    expr r = q + 8;
    return r;
}

func lost[] {
    expr q = malloc[64];
    io::print["x\n"];
}

func loops[b: big, n: i64] return[i64] {
    mut s: i64 = 0;
    limit[i = 0][i < n][i += 1] {
        expr snapshot = b;
        set s += weigh[snapshot];
        expr q = malloc[8];
        keep[q];
    };
    return s;
}

func weigh[b: big] return[i64] {
    return b.a[0];
}

func keep[q: i64] {
    io::out[q];
}

isolated func spin[] return[i64] = @asm {
    mov rbx, 1
    mov rax, rbx
    ret
};

func main[] return[i64] {
    expr unused = trim["x"];
    mut b: array[u8, 4];
    io::print[ffi[0, addr[b[0]]], "\n"];
    return 0;
}
