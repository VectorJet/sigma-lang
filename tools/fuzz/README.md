# Fuzzers

Short mutation and differential fuzzers from the toolchain security audit
(docs/security/AUDIT.md). They are not part of `make ci`; run them by hand
after changing an optimization pass or a backend.

- `sigil_diff.sigs`: random IL at -O0 against -O2, on arm64, amd64 and rv64.
  It found the range-analysis bounds-check deletion, the arm64 carry-fusion
  miscompile and four compiler crashes. Run it against the build before a
  change too: a new mismatch is the change's.
- `sigil_shrink.sigs`: shrinks a mismatch it found.

Run them with `python3 -I` from the repository root, one OUTDIR per worker,
one worker per core.
