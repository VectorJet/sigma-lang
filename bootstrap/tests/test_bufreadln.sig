// expect-out-raw: line oneline twoline three

use[std.io];

// Test bufreadln — reads lines from an in-memory buffer instead of stdin.
// A helper op fill_data uses @asm to populate the buffer with 3 lines.
// Then bufinit initializes the buffer reader, and a limit[3] loop
// calls bufreadln to extract each line, printing them via io.out.
//
// Expected output: "line oneline twoline three"
// (each bufreadln call correctly advances through the internal buffer)

declare op[fill_data(buf)] = @asm {
    // Populate buf with "line one\nline two\nline three\n"
    // Layout: offset 0-8 = "line one\n", offset 9-17 = "line two\n", offset 18-28 = "line three\n"
    mov dword [rdi], 0x656e696c      ; [0-3] "line" = 6c 69 6e 65
    mov dword [rdi+4], 0x656e6f20    ; [4-7] " one" = 20 6f 6e 65
    mov byte  [rdi+8], 0x0a          ; [8] newline
    mov dword [rdi+9], 0x656e696c    ; [9-12] "line"
    mov dword [rdi+13], 0x6f777420   ; [13-16] " two" = 20 74 77 6f
    mov byte  [rdi+17], 0x0a         ; [17] newline
    mov dword [rdi+18], 0x656e696c   ; [18-21] "line"
    mov dword [rdi+22], 0x72687420   ; [22-25] " thr" = 20 74 68 72
    mov word  [rdi+26], 0x6565       ; [26-27] "ee" = 65 65
    mov byte  [rdi+28], 0x0a         ; [28] newline
};

declare func[main]() return[void] {
    vec[byte][input_buf] size[64];
    vec[byte][line_buf] size[32];
    expr[bp] = addr[line_buf];
    expr[data_ptr] = addr[input_buf];

    // Fill the buffer with 3 lines of data
    eval fill_data[data_ptr];

    // Initialize buffer reader
    eval bufinit[data_ptr, 64];

    // Read and print each line
    limit[i = 0][i < 3][i += 1] {
        eval bufreadln[bp, 32];
        op io.out[str][bp];
    }
}
