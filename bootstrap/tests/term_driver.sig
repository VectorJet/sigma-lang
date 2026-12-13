// Interactive driver for std/term.sig — NOT part of the auto test suite
// (the test glob is tests/test_*.sig, so this file is skipped by
// run_all_tests.py). Run it in a real PTY (e.g. tmux) and verify output.
//
// Build & run:
//   qemu-x86_64 ./build/sigc tests/term_driver.sig -o build/term_driver.s
//   nasm -f elf64 build/term_driver.s -o build/term_driver.o
//   x86_64-linux-gnu-ld build/term_driver.o -o build/term_driver
//   tmux new-session -d -s termtest './build/term_driver'
//
// It prints "READY", waits for keys, prints each key code, and exits on
// 'q'. A lone ESC prints "ESC" and keeps running (verifies the getkey
// timeout fix). Then run `tmux send-keys -t termtest a b` etc. and capture
// the pane with `tmux capture-pane -t termtest -p`.
//
// Expected key codes: 'a'=97 'b'=98 up=1000 down=1001 right=1002 left=1003
// home=1004 end=1005 pgup=1006 pgdn=1007 del=1008 Ctrl+Q=17 Enter=10.
use[std.io];
use[std.term];

declare func[main()] return[void] {
    op io.out[str]["READY\n"];

    // window size before raw mode
    eval term.winsize[];
    op io.out[str]["rows="];
    op io.out[int][term[rows]];
    op io.out[str][" cols="];
    op io.out[int][term[cols]];
    op io.out[str]["\n"];

    eval term.rawon[];

    // read keys until 'q' (113); lone ESC prints ESC and keeps going
    limit[][][] {
        eval term.getkey[];
        expr[k] = term[key];
        op io.out[int][k];
        op io.out[str][" "];
        if[k == 113] {
            op io.out[str]["\nQUIT\n"];
            eval term.rawoff[];
            break;
        };
        if[k == 27] {
            op io.out[str]["ESC "];
        };
    };
}
