use[std.io];

// ═════════════════════════════════════════════════════════════════════════════
// Brainfuck Interpreter in Sigma
// Tape: 256 bytes. Program: read from stdin.
// ASCII: > 62, < 60, + 43, - 45, . 46, , 44, [ 91, ] 93
// ═════════════════════════════════════════════════════════════════════════════

// Global tape and program buffers
vec[byte][tape] size[256];
vec[byte][prog] size[512];

// ── scan_forward(ip, prog_ptr) ───────────────────────────────────────────────
// Called when tape[dp]==0 at a '['. Scans forward to matching ']'.
// Returns new ip (pointing just past the ']').
declare func[scan_forward(ip, pp)] return[num] {
    expr[depth] = 1;
    expr[i] = ip + 1;
    limit[][depth > 0][] {
        expr[c] = deref[pp + i];
        if[c == 91] {
            op set[depth] = depth + 1;
        } elif[c == 93] {
            op set[depth] = depth - 1;
        };
        op set[i] = i + 1;
    }
    i
}

// ── scan_backward(ip, prog_ptr) ───────────────────────────────────────────────
// Called when tape[dp]!=0 at a ']'. Scans backward to matching '['.
// Returns new ip (pointing just past the '[', i.e. to the loop body).
declare func[scan_backward(ip, pp)] return[num] {
    expr[depth] = 1;
    expr[i] = ip - 1;
    limit[][depth > 0][] {
        expr[c] = deref[pp + i];
        if[c == 93] {
            op set[depth] = depth + 1;
        } elif[c == 91] {
            op set[depth] = depth - 1;
        };
        op set[i] = i - 1;
    }
    i + 2
}

declare func[main()] return[void] {

    // Zero the tape
    expr[tp] = addr[tape];
    expr[zi] = 0;
    limit[][zi < 256][zi += 1] {
        op set[deref[tp + zi]] = 0;
    }

    // Read BF program from stdin
    expr[pp] = addr[prog];
    eval sys_read[0, pp, 511];
    expr[plen] = io[bytes_read];
    op set[deref[pp + plen]] = 0;

    // Single-byte output buffer for '.'
    vec[byte][ob] size[1];
    expr[obp] = addr[ob];

    // Interpreter state
    expr[ip] = 0;
    expr[dp] = 0;
    expr[done] = 0;

    // Main loop
    limit[][done == 0][] {
        expr[instr] = deref[pp + ip];

        if[instr == 0] {
            op set[done] = 1;
        };

        if[done == 0] {
            if[instr == 62] {
                op set[dp] = dp + 1;
                op set[ip] = ip + 1;
            } elif[instr == 60] {
                op set[dp] = dp - 1;
                op set[ip] = ip + 1;
            } elif[instr == 43] {
                expr[cv] = deref[tp + dp];
                op set[deref[tp + dp]] = cv + 1;
                op set[ip] = ip + 1;
            } elif[instr == 45] {
                expr[cv] = deref[tp + dp];
                op set[deref[tp + dp]] = cv - 1;
                op set[ip] = ip + 1;
            } elif[instr == 46] {
                op set[deref[obp]] = deref[tp + dp];
                eval sys_write[1, obp, 1];
                op set[ip] = ip + 1;
            } elif[instr == 44] {
                eval sys_read[0, tp + dp, 1];
                op set[ip] = ip + 1;
            } elif[instr == 91] {
                expr[cell] = deref[tp + dp];
                if[cell == 0] {
                    expr[nip] = scan_forward[ip, pp];
                    op set[ip] = nip;
                } else {
                    op set[ip] = ip + 1;
                };
            } elif[instr == 93] {
                expr[cell] = deref[tp + dp];
                if[cell != 0] {
                    expr[nip] = scan_backward[ip, pp];
                    op set[ip] = nip;
                } else {
                    op set[ip] = ip + 1;
                };
            } else {
                op set[ip] = ip + 1;
            };
        };
    }
}
