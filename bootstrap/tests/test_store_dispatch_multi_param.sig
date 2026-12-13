// test_store_dispatch_multi_param.sig — verifies store dispatch with multi-param pure-Sigma op
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// store[mp] defines op[emit_two(c1, c2)] as a pure-Sigma block body, dispatched with 2 args.
// Expected output: "AB\n"
// expect-out-raw: AB\n

use[mp];

store[mp] {
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
    };

    declare op[emit_two(c1, c2)] {
        expr[buf1] = addr[c1];
        eval sys_write[1, buf1, 1];
        expr[buf2] = addr[c2];
        eval sys_write[1, buf2, 1];
    };

    declare op[emit_one(c)] {
        expr[bp] = addr[c];
        eval sys_write[1, bp, 1];
    };
}

declare func[main] {
    op mp.emit_two[65, 66];   // prints 'A', 'B' via multi-param dispatch
    op mp.emit_one[10];        // prints newline via single-param dispatch
}
