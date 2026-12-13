// Regression for the gen_expr .ge_addr r11 clobber: when ANY use[.. as ..]
// alias is registered, resolve_ns_alias transitively clobbers r11 (via
// alias_hash), and addr[store[field]] reads the field name through
// [r11 + 16] right after the call. Pre-fix, r11 came back as a hash char and
// that deref faulted at address ~16 — a deterministic SIGSEGV on
// addr[aliased_store[field]] (qemu: uncaught target signal 11). The push r11
// guard around the call makes this compile and run.
// expect-out-raw: ok

use[std.fs as f2];
use[std.io];

declare func[main()] return[void] {
    expr[p] = addr[f2[fd]];
    op io.out[str]["ok"];
}
