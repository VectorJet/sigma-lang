# io

`std::io` is a hub; the implementation is here.

| Module | What |
|---|---|
| `fd` | `write` / `read` (the target's write(2) / read(2)), `STDIN/OUT/ERR_FILENO` |
| `stdio` | `eprint` over `slice[any]`, `readln` |
| `print` | `println` over `slice[any]` and the element printers |
| `reader`, `writer` | context + function-pointer interfaces; fd, stdin/stdout/stderr, memory and null sources/sinks |
| `buffered` | `bufw` / `bufr` over any writer / reader (caller's buffer); `buf_writer` / `buf_reader` with an embedded one |
| `format` | integers, hex, bool, UTF-8 chars, padding and floats on a writer |
| `terminal` | `is_tty`, window size, raw mode, ANSI output, `read_key` |

## Cancellation tokens (io/cancel)

`cancel_token_new[]` makes a shared flag; `cancelable[rt, tok]` is a runtime
that forwards to `rt` but reports `cancel_requested` once the token fires
and slices its fd waits, sleeps and cancelable parks (10 ms) so waiters
notice. Any API taking a runtime therefore gains token cancellation without
a new parameter. Tokens are one-word plain data (capturable by isolated
closures and threads); `clone` / `close` count references.
