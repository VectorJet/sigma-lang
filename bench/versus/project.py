#!/usr/bin/env python3
"""project.py DIR MODULES FUNCTIONS: the same program in C, Rust and Sigma,
in DIR/c, DIR/rust and DIR/sigma: MODULES files of FUNCTIONS functions, file
k calling into file (k - 1) / 4, and a main that calls them all. For
build times; see run.py."""
import pathlib
import sys

C = """int64_t m@K_f@J(int64_t a, int64_t b) {
    int64_t t = a * @P + b, odd = 0;
    for (int64_t i = 0; i < 8; i++) {
        if ((t + i) % 2 == 1) {
            t = t / 3 + @Q;
            odd++;
        } else {
            t = t * 5 + i;
        }
        t &= 65535;
    }
    return t + odd;
}
"""
RUST = """pub fn f@J(a: i64, b: i64) -> i64 {
    let mut t = a * @P + b;
    let mut odd = 0;
    for i in 0..8 {
        if (t + i) % 2 == 1 {
            t = t / 3 + @Q;
            odd += 1;
        } else {
            t = t * 5 + i;
        }
        t &= 65535;
    }
    t + odd
}
"""
SIGMA = """func f@J[a: i64, b: i64] return[i64] {
    mut t   = a * @P + b;
    mut odd = 0;
    over[i = 0 until 8] {
        if[(t + i) % 2 == 1] {
            set t = t / 3 + @Q;
            set odd += 1;
        } else {
            set t = t * 5 + i;
        };
        set t = t & 65535;
    };
    return t + odd;
}
"""
MAKEFILE = """OPT = -O2
CC = gcc
OUT = out
OBJ = $(patsubst %.c,$(OUT)/%.o,$(wildcard *.c))
$(OUT)/app: $(OBJ)
\t$(CC) -o $@ $(OBJ)
$(OUT)/%.o: %.c all.h
\t@mkdir -p $(OUT)
\t$(CC) $(OPT) -c -o $@ $<
"""


def main():
    top, modules, count = pathlib.Path(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
    c, rust, sigma = top / "c", top / "rust/src", top / "sigma"
    for d in (c, rust, sigma):
        d.mkdir(parents=True, exist_ok=True)
    for k in range(modules):
        def body(form):
            return "".join(form.replace("@K", str(k)).replace("@J", str(j))
                           .replace("@P", str(3 + (k * 7 + j * 5) % 90))
                           .replace("@Q", str(1 + (k * 11 + j * 3) % 70)) for j in range(count))
        def calls(form):
            return "".join(form.format(k=k, j=j) for j in range(count))
        up = (k - 1) // 4
        first = [f"    s += m{up}_f0(n, 1);\n", f"    s += crate::m{up}::f0(n, 1);\n",
                 f"    set s += m{up}::f0[n, 1];\n"] if k else ["", "", ""]
        (c / f"m{k}.c").write_text(
            '#include "all.h"\n' + body(C) + f"int64_t m{k}_run(int64_t n) {{\n    int64_t s = n;\n"
            + first[0] + calls("    s = m{k}_f{j}(s, {j});\n") + "    return s;\n}\n")
        (rust / f"m{k}.rs").write_text(
            body(RUST) + "pub fn run(n: i64) -> i64 {\n    let mut s = n;\n"
            + first[1] + calls("    s = f{j}(s, {j});\n") + "    s\n}\n")
        (sigma / f"m{k}.sig").write_text(
            (f"use[m{up}];\n" if k else "") + body(SIGMA)
            + "func run[n: i64] return[i64] {\n    mut s = n;\n"
            + first[2] + calls("    set s = f{j}[s, {j}];\n") + "    return s;\n}\n")

    def each(form):
        return "".join(form.format(k=k) for k in range(modules))
    (c / "all.h").write_text("#include <stdint.h>\n" + "".join(
        f"int64_t m{k}_f{j}(int64_t a, int64_t b);\n" for k in range(modules) for j in range(count))
        + each("int64_t m{k}_run(int64_t n);\n"))
    (c / "main.c").write_text('#include <stdio.h>\n#include "all.h"\nint main(void) {\n    int64_t s = 1;\n'
                              + each("    s = m{k}_run(s);\n") + '    printf("%lld\\n", (long long)s);\n}\n')
    (c / "Makefile").write_text(MAKEFILE)
    (rust / "main.rs").write_text(each("mod m{k};\n") + "fn main() {\n    let mut s = 1;\n"
                                  + each("    s = m{k}::run(s);\n") + '    println!("{}", s);\n}\n')
    (top / "rust/Cargo.toml").write_text(
        '[package]\nname = "app"\nversion = "0.1.0"\nedition = "2021"\n\n[workspace]\n')
    (sigma / "main.sig").write_text("use[std::io];\n" + each("use[m{k}];\n") + "func main[] {\n    mut s = 1;\n"
                                    + each("    set s = m{k}::run[s];\n") + '    io::print[s, "\\n"];\n}\n')
    (sigma / "SIGMA.toml").write_text('[project]\nname = "app"\n')


main()
