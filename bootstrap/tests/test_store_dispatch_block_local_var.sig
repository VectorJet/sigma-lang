// test_store_dispatch_block_local_var.sig — verifies pure-Sigma block body op with local vars
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// store[loc] defines op[repeat_char(ch, count)] with a loop and local vars inside the body.
// Expected output: "XXX\n"
// expect-out-raw: XXX\n

use[loc];

store[loc] {
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
    };

    declare op[repeat_char(ch, count)] {
        // Local var: buffer pointer
        expr[bp] = addr[ch];
        limit[i = 0][i < count][i += 1] {
            eval sys_write[1, bp, 1];
        }
    };
}

declare func[main] {
    op loc.repeat_char[88, 3];   // prints 'X' 3 times
    op loc.repeat_char[10, 1];   // prints newline
}
