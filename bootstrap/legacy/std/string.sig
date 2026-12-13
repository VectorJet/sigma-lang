// std/string.sig — String utilities
// Provides streq, strlen, strcopy, strcat, strtok, and byte-level editing
// helpers (strchr, strncmp, strncopy, strsub, strins, strdel) for
// null-terminated strings.
//
// Composes the byte-buffer primitives from the std/vec submodule
// (use[vec] → vec.strlen) — string length is a buffer measurement, so it
// lives in vec and string.slen delegates to it.
//
// Usage:
//   use[std.string];
//
//   eval string.streq[ptr_a, ptr_b];
//   expr[match] = string[result];      // 1 if equal, 0 if not
//
//   eval string.strlen[ptr];
//   expr[n] = string[len];             // byte count, not including null
//
//   eval string.strcopy[src, dst];
//   // dst contains a copy of src, null-terminated
//
//   eval string.strcat[dst, src];
//   // src is appended onto dst in-place; dst must have enough space
//
//   // Tokenization:
//   expr[pos] = 0;
//   expr[pp] = addr[pos];
//   eval string.strtok[line_ptr, tok_ptr, pp];
//   expr[found] = string[result];      // 1 if token found, 0 if exhausted
//
//   // Byte-level editing (used by the text editor):
//   eval string.strchr[ptr, c];
//   expr[idx] = string[result];        // index of first c, or -1
//
//   eval string.strncmp[ptr_a, ptr_b, n];
//   expr[match] = string[result];      // 1 if first n bytes match
//
//   eval string.strncopy[src, dst, n];
//   // copy at most n bytes from src into dst, always null-terminated
//
//   eval string.strsub[src, dst, start, n];
//   // copy substring src[start .. start+n) into dst, null-terminated
//
//   eval string.strins[dst, pos, c];
//   // insert byte c at position pos, shifting bytes right (dst needs room)
//
//   eval string.strdel[dst, pos];
//   // delete byte at position pos, shifting bytes left

use[vec];

store[string] {

    // ─── Shared result fields ────────────────────────────────────────────

    var[result];   // streq output: 1 if equal, 0 if not
    var[len];      // strlen output: byte count of last measured string

    // ─── streq(a, b) — compare two null-terminated byte strings ─────────
    // Sets result = 1 if equal, 0 if not.
    declare op[streq(a, b)] {
        expr[i] = 0;
        expr[done] = 0;
        limit[][done == 0][i += 1] {
            expr[ca] = deref[a + i];
            expr[cb] = deref[b + i];
            // elif: the guards are mutually exclusive — a byte mismatch always
            // wins over reaching the end of a. (The old pred[] arms were
            // independent ifs that both ran, making streq("", "x") == 1;
            // this elif fixes that quirk — see tests/test_string_streq.sig.)
            if[ca != cb] {
                op set[result] = 0;
                expr[done] = 1;
            } elif[ca == 0] {
                op set[result] = 1;
                expr[done] = 1;
            };
        };
    };

    // ─── slen(s) — length of a null-terminated string ──────────────────
    // Sets len = number of bytes before the null terminator. Delegates to
    // the byte-buffer primitive vec.strlen (std/vec submodule).
    declare op[slen(s)] {
        eval vec.strlen[s];
        expr[n] = vec[result];
        op set[len] = n;
    };

    // ─── strcopy(src, dst) — copy null-terminated string ─────────────────
    // Copies src into dst byte-by-byte including the null terminator.
    // dst must have enough space.
    declare op[strcopy(src, dst)] {
        expr[i] = 0;
        expr[done] = 0;
        limit[][done == 0][i += 1] {
            expr[ch] = deref[src + i];
            op set[deref[dst + i]] = ch;
            if[ch == 0] {
                expr[done] = 1;
            };
        };
    };

    // ─── strcat(dst, src) — append src onto end of dst ───────────────────
    // Finds the null terminator of dst, then copies src from there.
    // dst must have enough space to hold both strings.
    declare op[strcat(dst, src)] {
        // find end of dst
        mut expr[i] = 0;
        limit[][deref[dst + i] != 0][i += 1] {
        };
        // append src starting at dst[i]
        expr[j] = 0;
        expr[done] = 0;
        limit[][done == 0][j += 1] {
            expr[ch] = deref[src + j];
            op set[deref[dst + i]] = ch;
            op set[i] += 1;
            if[ch == 0] {
                expr[done] = 1;
            };
        };
    };

    // ─── strtok(src, dst, pos) — tokenize a string by whitespace ─────────
    //
    // Takes a source string pointer (src), a destination buffer pointer (dst),
    // and a pointer to an integer position variable (pos). Initialize *pos = 0
    // before the first call. Each call:
    //   1. Reads the current position from *pos
    //   2. Skips leading whitespace (spaces = 32, tabs = 9)
    //   3. Copies the next whitespace-delimited token into dst (null-terminated)
    //   4. Updates *pos to point past the token
    //   5. Sets result = 1 (token found) or 0 (no more tokens, *pos reset to 0)
    //
    // Typical usage:
    //   vec[byte][line] size[128];
    //   vec[byte][tok]  size[64];
    //   expr[lp] = addr[line];
    //   expr[tp] = addr[tok];
    //   expr[pos] = 0;
    //   expr[pp] = addr[pos];
    //   eval string.strcopy["hello world", lp];
    //   loop {
    //     eval string.strtok[lp, tp, pp];
    //     if[string[result] == 0] { halt; };
    //     op io.out[str][tp];       // "hello", then "world"
    //   };

    declare op[strtok(src, dst, pos)] {
        mut expr[i] = deref[pos];
        expr[done] = 0;

        // Phase 1: skip leading whitespace
        limit[][done == 0][] {
            expr[c] = deref[src + i];
            match[c] {
                [32, 9] {       // space or tab: keep skipping
                    op set[i] += 1;
                };
                [] {            // non-whitespace or null: stop skipping
                    op set[done] = 1;
                };
            };
        };

        // Check if exhausted (reached null terminator with no token found)
        // Note: *pos is NOT reset here — it already points to the null
        // terminator, so subsequent calls also detect exhaustion immediately.
        // Callers should set *pos = 0 before retokenizing a new string.
        if[deref[src + i] == 0] {
            op set[result] = 0;
        };

        // Phase 2: copy token into destination buffer
        if[deref[src + i] != 0] {
            expr[j] = 0;
            op set[done] = 0;
            limit[][done == 0][j += 1] {
                expr[c2] = deref[src + i + j];
                match[c2] {
                    [32, 9] {   // space or tab: token ends
                        op set[deref[dst + j]] = 0;
                        op set[deref[pos]] = i + j + 1;
                        op set[result] = 1;
                        op set[done] = 1;
                    };
                    [0] {       // null terminator: last token
                        op set[deref[dst + j]] = 0;
                        op set[deref[pos]] = i + j;
                        op set[result] = 1;
                        op set[done] = 1;
                    };
                    [] {        // regular character: copy
                        op set[deref[dst + j]] = c2;
                    };
                };
            };
        };
    };

    // ─── strchr(s, c) — find first occurrence of byte c ─────────────────
    // Sets result = index of first occurrence, or -1 if not found.
    //
    // Usage:
    //   eval string.strchr[ptr, 32];   // find first space
    //   expr[idx] = string[result];
    declare op[strchr(s, c)] {
        expr[i] = 0;
        expr[done] = 0;
        op set[result] = -1;
        limit[][done == 0][i += 1] {
            expr[ch] = deref[s + i];
            if[ch == 0] {
                op set[done] = 1;        // end of string: not found
            } elif[ch == c] {
                op set[result] = i;      // found at index i
                op set[done] = 1;
            };
        };
    };

    // ─── strncmp(a, b, n) — compare the first n bytes of two strings ────
    // Sets result = 1 if a and b match for the first n bytes (or until
    // either reaches its null terminator), else 0.
    //
    // Usage:
    //   eval string.strncmp[esc, "\x1b[", 2];  // match escape prefix
    //   expr[match] = string[result];
    declare op[strncmp(a, b, n)] {
        expr[i] = 0;
        expr[done] = 0;
        op set[result] = 1;
        limit[][done == 0][i += 1] {
            if[i >= n] {
                op set[done] = 1;        // checked n bytes: match
            } else {
                expr[ca] = deref[a + i];
                expr[cb] = deref[b + i];
                if[ca != cb] {
                    op set[result] = 0;  // mismatch
                    op set[done] = 1;
                } elif[ca == 0] {
                    op set[done] = 1;    // both hit null: match so far
                };
            };
        };
    };

    // ─── strncopy(src, dst, n) — copy at most n bytes, null-terminate ────
    // Copies src into dst, stopping after n bytes or at the null
    // terminator, whichever comes first. dst is always null-terminated,
    // so it must have room for at least n+1 bytes.
    //
    // Usage:
    //   eval string.strncopy[src, dst, 16];  // truncate to 16 chars
    declare op[strncopy(src, dst, n)] {
        expr[i] = 0;
        expr[done] = 0;
        limit[][done == 0][i += 1] {
            if[i >= n] {
                op set[deref[dst + n]] = 0;   // cap at n bytes
                op set[done] = 1;
            } else {
                expr[ch] = deref[src + i];
                op set[deref[dst + i]] = ch;
                if[ch == 0] {
                    op set[done] = 1;         // copied the null terminator
                };
            };
        };
    };

    // ─── strsub(src, dst, start, n) — copy substring into dst ───────────
    // Copies n bytes of src starting at offset start into dst (or fewer
    // if src ends early). dst is always null-terminated.
    //
    // Usage:
    //   eval string.strsub[line, dst, 3, 5];  // copy bytes 3..7
    declare op[strsub(src, dst, start, n)] {
        expr[i] = 0;
        expr[done] = 0;
        limit[][done == 0][i += 1] {
            if[i >= n] {
                op set[deref[dst + n]] = 0;   // cap at n bytes
                op set[done] = 1;
            } else {
                expr[ch] = deref[src + start + i];
                op set[deref[dst + i]] = ch;
                if[ch == 0] {
                    op set[done] = 1;         // copied the null terminator
                };
            };
        };
    };

    // ─── strins(dst, pos, c) — insert byte c at position pos ────────────
    // Shifts the bytes at [pos..] right by one and writes c at pos.
    // dst must have room for at least one more byte. The string is
    // re-null-terminated automatically.
    //
    // Usage:
    //   eval string.strins[line, col, 65];  // insert 'A' at column col
    declare op[strins(dst, pos, c)] {
        // find end of dst
        expr[end] = 0;
        limit[][deref[dst + end] != 0][end += 1] {
        };

        // shift right: move bytes at [pos..end-1] up by one, including
        // the null terminator at dst[end]
        expr[j] = end;
        limit[][j >= pos][j -= 1] {
            op set[deref[dst + j + 1]] = deref[dst + j];
        };

        // write new byte and keep terminator at the new end
        op set[deref[dst + pos]] = c;
        op set[deref[dst + end + 1]] = 0;
    };

    // ─── strdel(dst, pos) — delete byte at position pos ─────────────────
    // Shifts the bytes at [pos+1..] left by one, overwriting pos.
    // The null terminator moves with the string.
    //
    // Usage:
    //   eval string.strdel[line, col];  // delete char at column col
    declare op[strdel(dst, pos)] {
        expr[j] = pos;
        expr[done] = 0;
        limit[][done == 0][j += 1] {
            expr[ch] = deref[dst + j + 1];
            op set[deref[dst + j]] = ch;
            if[ch == 0] {
                op set[done] = 1;         // moved the null terminator
            };
        };
    };
}
