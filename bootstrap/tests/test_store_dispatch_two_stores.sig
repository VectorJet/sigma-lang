// test_store_dispatch_two_stores.sig — verifies dispatch to ops in two different stores
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// store[A] has op[greet] and store[B] has op[farewell].
// main dispatches to both stores.
// Expected output: "Hello\n"
// expect-out-raw: Hello\n

use[A];
use[B];

store[A] {
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
    };

    declare op[greet(ch)] {
        expr[bp] = addr[ch];
        eval sys_write[1, bp, 1];
    };
}

store[B] {
    // B's sys_write is separate from A's — same label name, different store context
    declare op[write_out(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
    };

    declare op[farewell(ch)] {
        expr[bp] = addr[ch];
        eval write_out[1, bp, 1];
    };
}

declare func[main] {
    op A.greet[72];        // 'H'
    op A.greet[101];       // 'e'
    op A.greet[108];       // 'l'
    op A.greet[108];       // 'l'
    op A.greet[111];       // 'o'
    op B.farewell[10];     // newline via B's store
}
