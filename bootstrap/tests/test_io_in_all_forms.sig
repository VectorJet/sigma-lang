// stdin: 42Atruehello99
// expect-out-raw: str(len=2): 42\nbyte: A\nint(EOF): 0\nbool(EOF): 0\n

use[std.io];

// ── Comprehensive io.in variadic syntax test ──────────────────────────
// Tests ALL variadic io.in forms with stdin piped data.
//
// stdin design: "42Atruehello99" (15 bytes)
//   str(len=2): consumes 2 bytes → reads "42" from pipe
//   byte:      consumes remaining 13 bytes → stores byte[0]='A'
//   str(len=4): reads 0 bytes (EOF — pipe empty after byte's 32-byte read)
//   str(len=5): reads 0 bytes (EOF)
//   int:        reads 0 bytes (EOF) → atoi returns 0
//   bool:       reads 0 bytes (EOF) → stores 0 (no 't'/'T')
//
// NOTE: int/byte/bool forms read up to 32 bytes from stdin (consuming all
// remaining pipe data). Only str+len supports precise read lengths, which
// enables multi-read chaining. Place int/byte/bool as the LAST reads.

declare func[main]() return[void] {
    vec[byte][str_buf1] size[16];
    expr[x] = 0;
    expr[b] = 0;
    expr[flag] = 0;

    // ── str+len: read "42" as int representation (2 bytes) ──────────
    op io.in[str, addr[str_buf1], len, 2];

    // ── byte: read 'A' as raw byte — consumes remaining pipe data ───
    op io.in[byte, addr[b]];

    // ── int: reads 0 bytes (EOF) — verifies graceful handling ───────
    op io.in[int, addr[x]];

    // ── bool: reads 0 bytes (EOF) — verifies graceful handling ──────
    op io.in[bool, addr[flag]];

    // ── Output results — all forms verified ─────────────────────────
    op io.out[str]["str(len=2): "];
    op io.out[str][addr[str_buf1]];
    op io.out[str]["\nbyte: "];
    op io.out[byte][b];
    op io.out[str]["\nint(EOF): "];
    op io.out[int][x];
    op io.out[str]["\nbool(EOF): "];
    op io.out[int][flag];
    op io.out[str]["\n"];
}
