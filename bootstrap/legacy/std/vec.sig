// ═════════════════════════════════════════════════════════════════════════════
// std/vec.sig — composable byte-buffer submodule
// ═════════════════════════════════════════════════════════════════════════════
//
// Generic byte-buffer primitives that higher-level stores (std/string, ...)
// build on. Nothing here knows about strings, files or terminals — it just
// reads and writes raw bytes through pointers.
//
// Import: use[std.vec];      (or use[vec] from inside std/)
//
//   eval vec.fill[buf, len, 0];     // zero len bytes
//   eval vec.strlen[s];             // length of null-terminated buffer
//   expr[n] = vec[result];          // read the shared result field
//
// The store is named `vec`, which also happens to be the language's vector
// declaration keyword — module names are just words, so keywords work as
// names with no special treatment.
//
// ═════════════════════════════════════════════════════════════════════════════

store[vec] {

    // ─── Shared result field ────────────────────────────────────────────

    var[result];   // strlen output: byte count of last measured buffer

    // ─── fill(buf, len, b) — write byte b into the first len bytes ──────

    declare op[fill(buf, len, b)] {
        expr[i] = 0;
        limit[][i < len][i += 1] {
            op set[deref[buf + i]] = b;
        };
    };

    // ─── strlen(s) — count bytes before the null terminator ─────────────
    // Sets result = number of bytes before the null byte at s[result].

    declare op[strlen(s)] {
        expr[i] = 0;
        limit[][deref[s + i] != 0][i += 1] {
        };
        op set[result] = i;
    };
}
