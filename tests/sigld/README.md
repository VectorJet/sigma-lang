# sigld tests

`tests/harness/sigld.sig` (`tools/tasks/sigld.sigs`) checks Sigma's
linker beyond the suites that already link through it (`make test`,
`test-frontend`, `test-gba` all use `build/sigld` once it is built):

- `inc/`: a two-module program relinked after edits. A small edit must be an
  incremental relink (`K902`) and an edit that outgrows the slack a full one
  (`K901`); each output must behave like a from-scratch link.
- error reports: an undefined symbol (`K002`), a duplicate definition (`K001`)
- `--gc-sections` drops an unreferenced function; two full links of the same
  inputs are byte-identical
- `libc.c`: a C program against static glibc (TLS, IFUNCs, errno, libm),
  linked plain and as a static PIE on amd64, arm64 and rv64; its output must
  match the gcc-linked build. It is also linked dynamically against
  `libc.so` with a checked `DT_RUNPATH`, and `copy.c` checks COPY relocations
  and their aliases.
- the sigIL fixture suite on amd64, arm64, rv64 and arm32 with `SIGLD=`
- sigil's assembler-backed object output: ET_REL header, section and symbol
  inspection, retained assembly sidecar, and an appended assembly fragment.
- sigc's opt-in dynamic mode: a real dynamic executable linked by sigld with
  `DT_NEEDED` and `DT_RUNPATH`; static linking remains the default.
