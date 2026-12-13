// Sigma Standard Library: std.io
// Provides basic I/O primitives on top of the composable syscall submodule
// std.sys (use[sys] → sys.sys_write / sys.sys_read). The io store keeps its
// own buffer state and high-level ops; raw syscalls live in sys.

use[sys];

store[io] {

    // ─── State Fields ───────────────────────────────────────────────────

    field[br_curr];      // current read position pointer
    field[br_end];       // end-of-buffer pointer
    field[str_len];      // string length computed by strlen

    // ─── High-level I/O operations (pure Sigma) ─────────────────────────

    // ─── strlen(s) — return length of null-terminated string in str_len ───

    declare op[strlen(s)] {
        expr[len] = 0;
        limit[][deref[s + len] != 0][len += 1] {
        }
        op set[str_len] = len;
    };

    // ─── out[str] — print a string to stdout ────────────────────────────

    declare op[out(s)] {
        eval strlen[s];
        eval sys.sys_write[1, s, str_len];
    };

    // ─── err_out[str] — print a string to stderr ────────────────────────

    declare op[err_out(s)] {
        eval strlen[s];
        eval sys.sys_write[2, s, str_len];
    };

    // ─── itoa_write(n, buf_end) — shared itoa helper ────────────────────

    declare op[itoa_write(n, buf_end)] {
        expr[val] = n;
        expr[curr] = buf_end;

        expr[is_neg] = 0;
        if[val < 0] {
            op set[is_neg] = 1;
            op set[val] = 0 - val;
        };

        if[val == 0] {
            op set[deref[curr]] = 48; // '0'
            op set[curr] = curr - 1;
        };

        limit[][val > 0][] {
            expr[digit] = val % 10;
            op set[deref[curr]] = digit + 48;
            op set[curr] = curr - 1;
            op set[val] = val / 10;
        }

        if[is_neg == 1] {
            op set[deref[curr]] = 45; // '-'
            op set[curr] = curr - 1;
        };

        // Returns curr + 1 in rax (which is saved during expression binding)
        expr[res] = curr + 1;
    };

    // ─── print(n) — print integer to stdout (stack-local buffer) ───────

    declare op[print(n)] {
        vec[byte][p_buf] size[32];
        expr[buf_ptr] = addr[p_buf];
        
        // Zero-initialize buffer to avoid garbage digits from previous calls
        expr[i] = 0;
        limit[][i < 32][i += 1] {
            op set[deref[buf_ptr + i]] = 0;
        }

        expr[buf_end] = buf_ptr + 31;
        eval itoa_write[n, buf_end];
        
        // Find start of string in the zero-initialized buffer
        expr[start] = buf_ptr;
        limit[][deref[start] == 0][start += 1] {
        }
        
        expr[len] = buf_end - start + 1;
        eval sys.sys_write[1, start, len];
    };

    // ─── err_print(n) — print integer to stderr (stack-local buffer) ───

    declare op[err_print(n)] {
        vec[byte][p_buf] size[32];
        expr[buf_ptr] = addr[p_buf];
        expr[i] = 0;
        limit[][i < 32][i += 1] {
            op set[deref[buf_ptr + i]] = 0;
        }
        expr[buf_end] = buf_ptr + 31;
        eval itoa_write[n, buf_end];
        expr[start] = buf_ptr;
        limit[][deref[start] == 0][start += 1] {
        }
        expr[len] = buf_end - start + 1;
        eval sys.sys_write[2, start, len];
    };

    // ─── println(n) — print integer + newline (stack-local buffer) ──────

    declare op[println(n)] {
        eval print[n];
        vec[byte][nl_buf] size[1];
        op set[deref[addr[nl_buf]]] = 10; // newline
        eval sys.sys_write[1, addr[nl_buf], 1];
    };

    // ─── err_println(n) — print integer + newline (stack-local buffer) ──

    declare op[err_println(n)] {
        eval err_print[n];
        vec[byte][nl_buf] size[1];
        op set[deref[addr[nl_buf]]] = 10;
        eval sys.sys_write[2, addr[nl_buf], 1];
    };

    // ─── in(buf, len) — read raw bytes from stdin, null-terminated ────────
    //
    // Reads up to len bytes from stdin into buf, then null-terminates.
    // sys.sys_read returns the actual number of bytes read in rax.

    declare op[in(buf, len)] {
        expr[n] = sys.sys_read[0, buf, len];
        if[n > 0] {
            op set[deref[buf + n]] = 0;
        };
    };

    // ─── readln(buf, len) — read line into caller's buffer, null-terminated ─
    //
    // Reads stdin into buf, strips trailing newline/carriage return,
    // and null-terminates the result.

    declare op[readln(buf, len)] {
        expr[n] = sys.sys_read[0, buf, len];
        
        if[n > 0] {
            expr[found] = 0;
            expr[i] = 0;
            limit[][i < n][i += 1] {
                expr[c] = deref[buf + i];
                if[found == 0] {
                    if[c == 10] { // newline
                        op set[deref[buf + i]] = 0;
                        op set[found] = 1;
                    } elif[c == 13] { // carriage return
                        op set[deref[buf + i]] = 0;
                        op set[found] = 1;
                    };
                };
            }
            if[found == 0] {
                // Null-terminate at the end
                expr[end_idx] = n;
                if[end_idx > len] {
                    op set[end_idx] = len;
                };
                op set[deref[buf + end_idx]] = 0;
            };
        };
    };

    // ─── bufinit(src, len) — initialize buffer reader ───────────────────

    declare op[bufinit(src, len)] {
        op set[br_curr] = src;
        op set[br_end] = src + len;
    };

    // ─── bufreadln(dst, dst_size) — read next line from buffer ─────────
    //
    // Reads the next line from the in-memory buffer previously set up
    // by bufinit. Strips newline/carriage return, null-terminates.

    declare op[bufreadln(dst, dst_size)] {
        expr[curr] = br_curr;
        expr[end] = br_end;
        
        if[curr >= end] {
            op set[deref[dst]] = 0;
        };
        
        if[curr < end] {
            expr[rcx] = 0;
            expr[done] = 0;
            limit[][done == 0][] {
                if[curr >= end] {
                    op set[done] = 1;
                };
                if[done == 0] {
                    if[rcx >= dst_size] {
                        op set[done] = 1;
                    };
                    if[done == 0] {
                        expr[c] = deref[curr];
                        if[c == 10] {
                            op set[curr] = curr + 1;
                            op set[done] = 1;
                        } elif[c == 13] {
                            op set[curr] = curr + 1;
                            op set[done] = 1;
                        } else {
                            op set[deref[dst + rcx]] = c;
                            op set[rcx] = rcx + 1;
                            op set[curr] = curr + 1;
                        };
                    };
                };
            }
            
            op set[deref[dst + rcx]] = 0;
            op set[br_curr] = curr;
        };
    };

    // ─── Convenience ops: io.in (alias for common readln patterns) ──────

    // ─── in_str(buf, len) — alias for readln (reads a line into string buffer)
    //
    // Usage: vec[byte][buf] size[64];
    //        expr[bp] = addr[buf];
    //        eval in_str[bp, 64];
    //        op io.out[str][bp];

    declare op[in_str(buf, len)] {
        eval readln[buf, len];
    };

    // ─── in_int(buf, len, x_ptr) — read a line, parse integer, store at x_ptr
    //
    // Reads a line from stdin into a temp buffer, then converts the
    // string to an integer and stores the result at x_ptr.
    // Returns the integer value via the expr binding convention.
    //
    // Usage: expr[x] = 0;
    //        vec[byte][tmp] size[16];
    //        expr[tp] = addr[tmp];
    //        eval in_int[tp, 16, addr[x]];
    //        op io.out[int][x];

    declare op[in_int(buf, len, x_ptr)] {
        eval readln[buf, len];
        expr[val] = 0;
        expr[sign] = 1;
        expr[i] = 0;
        expr[c] = deref[buf];
        if[c == 45] { // '-'
            op set[sign] = -1;
            op set[i] = 1;
        } elif[c == 43] { // '+'
            op set[i] = 1;
        };
        limit[][deref[buf + i] >= 48 && deref[buf + i] <= 57][i += 1] {
            expr[digit] = deref[buf + i] - 48;
            op set[val] = val * 10 + digit;
        }
        op set[deref[x_ptr]] = val * sign;
    };
}
