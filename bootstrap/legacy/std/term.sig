// std/term.sig — Raw-mode terminal control for full-screen TUIs
//
// Provides:
//   term.rawon[]            — save termios, switch to raw mode (no echo,
//                             no line buffering, VMIN=1, VTIME=0)
//   term.rawoff[]           — restore the saved termios
//   term.getkey[]           — read one key, result in term[key]
//   term.winsize[]          — terminal rows/cols in term[rows]/term[cols]
//   term.sys_ioctl[fd, req, arg] — generic ioctl wrapper (syscall 16)
//   term.write[s]           — write a null-terminated string to stdout
//   term.clear[]            — clear screen + home cursor  (\x1b[2J\x1b[H)
//   term.home[]             — home cursor                     (\x1b[H)
//   term.move[r, c]         — position cursor (1-based)  (\x1b[r;cH)
//   term.hide_cursor[]      — hide cursor                     (\x1b[?25l)
//   term.show_cursor[]      — show cursor                     (\x1b[?25h)
//
// Key codes from getkey():
//   0-255      — raw byte (letters, digits, Enter=10, Tab=9, Backspace=127,
//                Ctrl+X=24, Ctrl+S=19, Ctrl+Q=17, Esc=27, ...)
//   1000 up, 1001 down, 1002 right, 1003 left
//   1004 home, 1005 end, 1006 pgup, 1007 pgdn, 1008 delete
//
// A lone ESC returns 27 after a ~100ms timeout: getkey() temporarily
// switches the tty to VMIN=0/VTIME=1 while reading escape-sequence bytes,
// so a bare ESC (no following bytes) does not block the caller.
//
// Implementation notes:
//   - Sigma has no bitwise operators, so termios flag manipulation lives
//     in the @asm bodies (rawon/rawoff).
//   - The kernel termios struct is 36 bytes on x86-64:
//       +0  c_iflag, +4  c_oflag, +8  c_cflag, +12 c_lflag
//       +16 c_line,  +17 c_cc[19]   (VMIN at +23, VTIME at +22)
//   - ioctl constants: TCGETS=0x5401, TCSETS=0x5402, TIOCGWINSZ=0x5413.
//
// Usage (after importing use[std.term]):
//   eval term.rawon[];
//   eval term.getkey[];
//   expr[k] = term[key];
//   eval term.rawoff[];

// Raw syscalls (ioctl/read/write) are dispatched through the composable
// submodule std.sys (use[sys]) — the @asm bodies set up the registers and
// `call sys_sys_ioctl` / `sys_sys_read` / `sys_sys_write`.

use[sys];

store[term] {

    // ─── State ─────────────────────────────────────────────────────────

    vec[byte][termios] size[36];   // current termios settings
    vec[byte][saved]   size[36];   // original settings (for rawoff)
    vec[byte][wsize]   size[8];    // struct winsize (row, col, xpixel, ypixel)
    vec[byte][kb]      size[8];    // key buffer (kb[0] first byte, +1..+7 seq)

    var[key];          // last key code from getkey
    var[rows];         // terminal rows from winsize
    var[cols];         // terminal columns from winsize
    var[bytes_read];   // bytes read by the raw stdin read

    // ─── rawon() — save termios and enter raw mode ──────────────────────
    // Clears ICANON|ECHO|ISIG|IEXTEN|ECHONL in c_lflag, OPOST in c_oflag,
    // the input conversions in c_iflag, CSIZE|PARENB -> CS8 in c_cflag,
    // and sets VMIN=1, VTIME=0. (Same flags as POSIX cfmakeraw.)

    declare op[rawon()] = @asm {
        // tcgetattr(0, TCGETS=0x5401, &termios)
        mov rdi, 0
        mov rsi, 0x5401
        lea rdx, [var_term_termios]
        call sys_sys_ioctl

        // save original settings — 36 bytes = 9 dwords (NOT 9 qwords:
        // movsq would copy 72 bytes and clobber wsize/kb/key/rows/cols)
        mov rcx, 9
        lea rsi, [var_term_termios]
        lea rdi, [var_term_saved]
        cld
        rep movsd

        // c_lflag: clear ICANON(2)|ECHO(8)|ISIG(1)|IEXTEN(0x8000)|ECHONL(0x40)
        mov eax, [var_term_termios + 12]
        and eax, 0xFFFF7FB4         ; ~0x804B
        mov [var_term_termios + 12], eax

        // c_iflag: clear IGNBRK|BRKINT|PARMRK|ISTRIP|INLCR|IGNCR|ICRNL|IXON
        mov eax, [var_term_termios + 0]
        and eax, 0xFFFFFA14         ; ~0x5EB
        mov [var_term_termios + 0], eax

        // c_oflag: clear OPOST
        mov eax, [var_term_termios + 4]
        and eax, 0xFFFFFFFE         ; ~1
        mov [var_term_termios + 4], eax

        // c_cflag: clear CSIZE|PARENB (0x130), set CS8 (0x30)
        mov eax, [var_term_termios + 8]
        and eax, 0xFFFFFECF         ; ~0x130
        or eax, 0x30
        mov [var_term_termios + 8], eax

        // c_cc[VMIN]=1 at +23, c_cc[VTIME]=0 at +22
        mov byte [var_term_termios + 23], 1
        mov byte [var_term_termios + 22], 0

        // tcsetattr(0, TCSETS=0x5402, &termios)
        mov rdi, 0
        mov rsi, 0x5402
        lea rdx, [var_term_termios]
        call sys_sys_ioctl
    };

    // ─── rawoff() — restore the original termios ────────────────────────

    declare op[rawoff()] = @asm {
        mov rdi, 0
        mov rsi, 0x5402
        lea rdx, [var_term_saved]
        call sys_sys_ioctl
    };

    // ─── winsize() — read terminal dimensions (TIOCGWINSZ=0x5413) ───────
    // struct winsize: u16 rows, u16 cols, u16 xpixel, u16 ypixel.

    declare op[winsize()] = @asm {
        mov rdi, 0
        mov rsi, 0x5413
        lea rdx, [var_term_wsize]
        call sys_sys_ioctl

        movzx eax, word [var_term_wsize]
        mov [var_term_rows], rax
        movzx eax, word [var_term_wsize + 2]
        mov [var_term_cols], rax
    };

    // ─── rd0() — blocking read of 1 byte from stdin into kb[0] ──────────
    // In raw mode (VMIN=1, VTIME=0) reads return as soon as a byte arrives.

    declare op[rd0()] = @asm {
        mov rdi, 0
        lea rsi, [var_term_kb]
        mov rdx, 1
        call sys_sys_read
        mov [var_term_bytes_read], rax
    };

    // ─── rdn() — timed read of up to 7 bytes after ESC into kb[1..7] ────
    // Temporarily sets VMIN=0/VTIME=1 (100ms timeout): returns immediately
    // with the bytes already buffered (the terminal writes a whole escape
    // sequence atomically), or 0 bytes after 100ms for a lone ESC. Then
    // restores VMIN=1/VTIME=0 so the next getkey's rd0() blocks normally.
    // bytes_read = number of sequence bytes received.

    declare op[rdn()] = @asm {
        mov byte [var_term_termios + 23], 0   ; VMIN = 0
        mov byte [var_term_termios + 22], 1   ; VTIME = 1 (100ms)
        mov rdi, 0
        mov rsi, 0x5402
        lea rdx, [var_term_termios]
        call sys_sys_ioctl

        mov rdi, 0
        lea rsi, [var_term_kb + 1]
        mov rdx, 7
        call sys_sys_read
        mov [var_term_bytes_read], rax

        mov byte [var_term_termios + 23], 1   ; restore VMIN = 1
        mov byte [var_term_termios + 22], 0   ; VTIME = 0
        mov rdi, 0
        mov rsi, 0x5402
        lea rdx, [var_term_termios]
        call sys_sys_ioctl
    };

    // ─── getkey() — read one key (or escape sequence) into term[key] ────
    // Single bytes pass through as-is. After ESC, up to 7 sequence bytes
    // are read with a 100ms timeout (rdn); a lone ESC yields n=0 -> 27.
    // Decoded sequences:
    //   \x1b[A up, \x1b[B down, \x1b[C right, \x1b[D left,
    //   \x1b[H/\x1b[1~ home, \x1b[F/\x1b[4~ end,
    //   \x1b[5~ pgup, \x1b[6~ pgdn, \x1b[3~ delete.

    declare op[getkey()] {
        eval rd0[];
        expr[b0] = kb[0];

        if[b0 != 27] {
            op set[key] = b0;
        } else {
            // escape sequence — read remaining bytes with a 100ms timeout
            eval rdn[];
            expr[n] = bytes_read;

            if[n == 0] {
                op set[key] = 27;      // lone ESC
            } else {
                expr[b1] = kb[1];

                if[b1 == 91] {         // '['
                    if[n >= 2] {
                        expr[b2] = kb[2];
                        if[b2 == 65] {        // A -> up
                            op set[key] = 1000;
                        } elif[b2 == 66] {    // B -> down
                            op set[key] = 1001;
                        } elif[b2 == 67] {    // C -> right
                            op set[key] = 1002;
                        } elif[b2 == 68] {    // D -> left
                            op set[key] = 1003;
                        } elif[b2 == 72] {    // H -> home
                            op set[key] = 1004;
                        } elif[b2 == 70] {    // F -> end
                            op set[key] = 1005;
                        } elif[b2 == 49] {    // '1' '~' -> home (xterm)
                            if[n >= 3] {
                                expr[b3] = kb[3];
                                if[b3 == 126] {
                                    op set[key] = 1004;
                                } else {
                                    op set[key] = 27;
                                };
                            } else {
                                op set[key] = 27;
                            };
                        } elif[b2 == 52] {    // '4' '~' -> end (xterm)
                            if[n >= 3] {
                                expr[b3] = kb[3];
                                if[b3 == 126] {
                                    op set[key] = 1005;
                                } else {
                                    op set[key] = 27;
                                };
                            } else {
                                op set[key] = 27;
                            };
                        } elif[b2 == 51] {    // '3' '~' -> delete
                            if[n >= 3] {
                                expr[b3] = kb[3];
                                if[b3 == 126] {
                                    op set[key] = 1008;
                                } else {
                                    op set[key] = 27;
                                };
                            } else {
                                op set[key] = 27;
                            };
                        } elif[b2 == 53] {    // '5' '~' -> pgup
                            if[n >= 3] {
                                expr[b3] = kb[3];
                                if[b3 == 126] {
                                    op set[key] = 1006;
                                } else {
                                    op set[key] = 27;
                                };
                            } else {
                                op set[key] = 27;
                            };
                        } elif[b2 == 54] {    // '6' '~' -> pgdn
                            if[n >= 3] {
                                expr[b3] = kb[3];
                                if[b3 == 126] {
                                    op set[key] = 1007;
                                } else {
                                    op set[key] = 27;
                                };
                            } else {
                                op set[key] = 27;
                            };
                        } else {
                            op set[key] = 27;
                        };
                    } else {
                        op set[key] = 27;
                    };
                } elif[b1 == 79] {    // 'O' (some terminals)
                    if[n >= 2] {
                        expr[b2] = kb[2];
                        if[b2 == 72] {        // H -> home
                            op set[key] = 1004;
                        } elif[b2 == 70] {    // F -> end
                            op set[key] = 1005;
                        } else {
                            op set[key] = 27;
                        };
                    } else {
                        op set[key] = 27;
                    };
                } else {
                    op set[key] = 27;
                };
            };
        };
    };

    // ─── wr1(buf, len) — write bytes to stdout (syscall 1) ──────────────

    declare op[wr1(buf, len)] = @asm {
        mov rdi, 1
        mov rsi, [var_term_buf]
        mov rdx, [var_term_len]
        call sys_sys_write
    };

    // ─── write(s) — write a null-terminated string to stdout ────────────

    declare op[write(s)] {
        expr[n] = 0;
        limit[][deref[s + n] != 0][n += 1] {
        };
        eval wr1[s, n];
    };

    // ─── ANSI escape helpers ────────────────────────────────────────────

    declare op[clear()] {
        eval write["\x1b[2J\x1b[H"];
    };

    declare op[home()] {
        eval write["\x1b[H"];
    };

    // move(r, c) — position cursor at 1-based row/col (zero-padded 3 digits,
    // which terminals accept, e.g. "\x1b[001;005H")

    declare op[move(r, c)] {
        vec[byte][mbuf] size[16];
        expr[mp] = addr[mbuf];
        op set[deref[mp]] = 27;       // ESC
        op set[deref[mp + 1]] = 91;   // '['
        expr[rh] = r / 100;
        expr[rt] = (r % 100) / 10;
        expr[ru] = r % 10;
        op set[deref[mp + 2]] = rh + 48;
        op set[deref[mp + 3]] = rt + 48;
        op set[deref[mp + 4]] = ru + 48;
        op set[deref[mp + 5]] = 59;   // ';'
        expr[ch] = c / 100;
        expr[ct] = (c % 100) / 10;
        expr[cu] = c % 10;
        op set[deref[mp + 6]] = ch + 48;
        op set[deref[mp + 7]] = ct + 48;
        op set[deref[mp + 8]] = cu + 48;
        op set[deref[mp + 9]] = 72;   // 'H'
        op set[deref[mp + 10]] = 0;   // null
        eval write[mp];
    };

    declare op[hide_cursor()] {
        eval write["\x1b[?25l"];
    };

    declare op[show_cursor()] {
        eval write["\x1b[?25h"];
    };
}
