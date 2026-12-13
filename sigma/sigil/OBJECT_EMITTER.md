# Native ELF object emission in sigil

## Status

`sigil --object` writes ELF `ET_REL` itself for the four ELF targets:
`amd64_sysv`, `arm64`, `rv64` and `arm32` (not `amd64_win`). No GNU as, compiler
driver or other subprocess is involved.

```sh
sigil -t arm64 --object -o program.o program.sigil
```

`sigc` and `sigcc -c` always use this path (see [Compiler pipeline](#compiler-pipeline)).
GNU as is used only as the oracle in differential tests.

## Architecture

There are three layers. Each one knows nothing about the layer before it.

### ELF container: `objelf.c`

The architecture-neutral writer owns:

- ELF32/ELF64 little-endian `ET_REL` headers and section tables.
- `PROGBITS` and `NOBITS` sections, alignment, groups and section-name tables.
- Local, global and weak symbols, in the local-first order ELF requires.
- `REL` and `RELA` records, symbol indexes, `sh_link` and `sh_info`.
- Each target's ELF machine ID, ABI flags and relocation record width.

### Built-in assembler: `as/`

The assembler turns GAS-syntax statements into bytes, symbols and relocations
in an `ObjELF`:

- `as.c` handles parsing, directives, sections, symbols, layout and fixups.
- `as_amd64.c`, `as_arm64.c`, `as_rv64.c` and `as_arm32.c` hold the
  instruction encoders.
- `as_dwarf.c` writes `.debug_line` and `.eh_frame`.

`as_arch_for(target)` selects the encoder. The interface is `as_open`,
`as_text`, `as_insn`, `as_raw` and `as_close` (`as/as.h`).

### Feeding the assembler: `main.c`

By default the backends' `emitfn`/`emitdat` still write GAS text. With
`--object`, `outf` is a `fopencookie` stream (`as_stream_write`), so each
whole line goes to `as_text` as it is written. The text is never fully
built in memory and never touches disk.

A backend can also skip the text and pass statements directly:

- `emit_sync()` first delivers every line written so far.
- Then `as_raw` passes raw bytes; the shared `emit.c` does this for pending
  `.byte` data.
- arm64 also builds instruction statements itself (`dcommit` →
  `a64_insn`, `emitf_direct` in `arm64/emit.c`). With `SIGIL_AS_CHECK=1`,
  each direct statement is checked against what its text would have parsed
  to.

The text path stays the reference. `--assembly-output` (used by `-g`
builds) and `SIGIL_OBJECT_TEXT` capture the whole text, then assemble it
at the end.

## Cost of the text round trip

Measured 2026-11-25 on an aarch64 host with the native `build/sigil`
(arm64 target). The input was the newest `.sigil` of each of the 1003
modules in `.sigma-cache/mod/arm64` and `.sigma-cache/std/mod/arm64`
(79 MB in total), counted with `perf stat`:

| mode | user instructions | task-clock |
|---|---|---|
| `-o /dev/null` (text only) | 149.8 G | 33.1 s |
| `--object` | 167.3 G | 38.5 s |

- **Assembler cost:** parsing, encoding, layout and ELF writing are about
  10% of sigil's instructions and 14% of its time on this set.
- **Text formatting:** in the text-only run, printf/stdio/memcpy self time
  is at most 4.9% and the `emit*` functions are 1.6%. So formatting costs
  at most about 6%.
- **Larger hotspots:** in a flat `--object` profile, `range.c` and `ssa.c`
  are about 16% each, led by `filluse` and `viewval`.

Removing text completely would therefore save at most about a fifth of
sigil's time, and less than that for a whole `sigc` build. Extending the
arm64-style direct path to the most frequent statements of each target
is the incremental way to get it, with the text path kept as the fallback.

## Test strategy

- **`make -C sigma/sigil check-objelf`** runs `tools/test_objelf.sigs`:
  - the `tests/objelf.c` container unit test for every target;
  - native objects from sigil itself, checked with readelf and a disassembler
    (llvm-objdump if present, else GNU objdump) and linked and run where a
    toolchain is present.
- **`tools/test_objas.sigs <target>`** diffs the built-in assembler
  against GNU as 2.44. It covers the backend corpus and the hand-written
  cases in `test/as/`. With `QBEFLAGS=-g`, it also covers line tables and
  CFI.
- **`SIGIL_AS_CHECK=1`** cross-checks arm64's direct statements against
  their text.
- **`tools/tasks/sigil/debug.sigs`** checks `-g` objects in gdb.

## Research references

- Go's `cmd/internal/obj` is a reference for target-neutral machine instructions,
  architecture encoders and relocation modeling. Go's assembler emits its own
  `goobj` container, not ELF `ET_REL`.
- Go's linker `cmd/link/internal/ld/elf.go` is a reference for ELF section and
  symbol serialization.
- GNU Binutils GAS target files are references for target instruction fixups and
  relocation selection; BFD's ELF target files and `include/elf/` headers are
  references for ABI relocation definitions.
- These source trees are design references, not implementation dependencies.
  Binutils code is GPL-licensed and has not been copied into sigil.

## Directive and metadata coverage

The built-in assembler (`as/`) matches GNU as 2.44 on these, checked by
`tools/test_objas.sigs` against the hand-written cases in `test/as/` (shared
`*.s` files and per-target `test/as/<target>/*.s`):

- Section groups: `"G"` flag with a signature and optional `comdat`. A
  `.group` section is written per signature, and member relocation sections
  join the group. An undefined signature becomes a local symbol, as in GAS.
  Grouped sections can share a name.
- `.pushsection`/`.popsection`/`.previous`, `"M"` entry sizes, the `R`/`e`
  flags, and the `note`, `init_array`, `fini_array` and `preinit_array`
  types (also inferred from the section name, as GAS does).
- `.lcomm`: allocated after the explicit `.bss` contents (GAS's bss
  subsection 1) and aligned by size up to 8.
- `.ARM.attributes`: derived from the instructions actually used, as GAS
  does without `-march` (pre-v4, v4, or v4T plus Thumb-1), with
  `.eabi_attribute` overrides. `.arch`, `.cpu`, `.fpu` and
  `Tag_compatibility` are rejected.
- `.riscv.attributes`: binutils' default `rv64imafd` string, plus
  `.attribute` (named or numeric tags). An arch string is canonicalized
  under ISA spec 2.2: `g` expansion, implied `f`/`zmmul`/`zaamo`/`zalrsc`,
  zicsr/zifencei folded into the base, and canonical order. It also sets
  the RVC and float-ABI `e_flags`. Privileged-spec tags are rejected.

## Debug information and call frames

`as/as_dwarf.c` replaces GNU as for `-g` builds. It records `.file`/`.loc`
rows and `.cfi_*` instructions during the final layout pass, then writes
`.debug_line` (DWARF 3, as GNU as writes it without `.file 0`) and
`.eh_frame` directly. The encodings are byte-identical to binutils 2.44:

- **Line table:**
  - Special opcodes, `const_add_pc` and `advance_pc` are chosen by GAS's
    `emit_inc_line_addr`.
  - There is one sequence per section, ending before the section's
    trailing alignment padding.
  - A second `.loc` before any instruction flushes the first.
  - An empty table is written when the source supplies its own
    `.debug_info`.
- **Call frames:**
  - A CIE is shared when its instructions are a prefix of an FDE's leading
    instructions (newest CIE first).
  - Entries are padded with `DW_CFA_nop` to 4 bytes, and the last FDE to
    the address size.
  - FDE start addresses use pc-relative `sdata4`.
- **RISC-V:** line advances use `fixed_advance_pc` with ADD16/SUB16 pairs
  (and `set_address` beyond 50000 bytes). FDE ranges use ADD32/SUB32.
  Advances that cross a GAS fragment carry SETn/SUBn relocations. A
  fragment ends after a branch or jump, a `lui`/`auipc`, a call,
  HI20/TPREL relocations, alignment directives, and `.fill`/`.skip`.

The supported CFI directives are:
`startproc`, `endproc`, `def_cfa`, `def_cfa_register`, `def_cfa_offset`,
`adjust_cfa_offset`, `offset`, `rel_offset`, `restore`, `undefined`,
`same_value`, `register`, `remember_state`, `restore_state`, `escape`,
`signal_frame`, `return_column`, `window_save`/`negate_ra_state`, and
`sections .eh_frame`. Not supported: `.cfi_startproc simple`,
personality/LSDA, `.debug_frame`, and `.file 0`/MD5 (DWARF 5 line tables).

Run `QBEFLAGS=-g build/sigc run sigma/sigil/tools/test_objas.sigs <target>` (from the repository root) to diff every corpus
program built with `-g`. `test/as/<target>/dwarf.s` covers the directives
the backends do not emit. `tools/tasks/sigil/debug.sigs` links native `-g` objects
and checks lines, parameters, globals and unwinding in gdb.

## Compiler pipeline

`sigc` (`driver.sig`, the module scheduler in `features/build/schedule.sig`,
and the frozen stage-0 `unit_assemble`) always calls `sigil --object`;
`-g` builds no longer go through an external assembler. `sigcc -c` forwards
`-g` and `-O<n>` to `sigil --object`. GNU as is now only the differential
oracle in tests.

## PIC, GOT and TLS

`sigil --pic` (set by `sigcc -fPIE` and `sigc --pie`) sends references to
symbols the module does not define through the GOT, and calls them through
PLT relocations. Thread-locals defined elsewhere use initial-exec TLS.
`--pic=shared` (`sigcc -fPIC`, `sigc --shared`) uses general-dynamic TLS for
every thread-local, through local `__sigil_tlsgd.<name>` stubs. The assembler encodes
these relocations, all checked against GNU as in `test/as/<target>/tls.s`:

| | amd64 | arm64 | rv64 |
|---|---|---|---|
| GOT | `GOTPCRELX`, `REX_GOTPCRELX` | `ADR_GOT_PAGE`, `LD64_GOT_LO12_NC` | `GOT_HI20` |
| Initial-exec TLS | `GOTTPOFF` | `TLSIE_ADR_GOTTPREL_PAGE21`, `TLSIE_LD64_GOTTPREL_LO12_NC` (`:gottprel:`, `:gottprel_lo12:`) | `TLS_GOT_HI20` (`la.tls.ie`) |
| Local-exec TLS | `TPOFF32` | `TLSLE_ADD_TPREL_*` | `TPREL_*` |
| General-dynamic TLS | `TLSGD` (`@tlsgd`) | `TLSGD_ADR_PAGE21`, `TLSGD_ADD_LO12_NC` (`:tlsgd:`, `:tlsgd_lo12:`) | `TLS_GD_HI20` (`la.tls.gd`) |

As in GAS, a symbol referenced by a TLS relocation becomes `STT_TLS`.

sigld links these objects in four ways:
- statically;
- as static PIEs;
- dynamically against `libc.so`;
- into shared libraries (`sigld -shared`).

`tests/integration/sigcc-pic` (`tools/tasks/sigcc.sigs`) covers all four on
amd64, arm64 and rv64. Data objects carry `.type`/`.size`, because
shared libraries need symbol sizes.

## Next steps

- Extend direct statement emission (`as_insn`/`as_raw` after `emit_sync`)
  beyond arm64. Do it only where a profile shows the text round trip
  matters, and add a `SIGIL_AS_CHECK` equivalent for each target.
- Not supported yet: `.cfi_startproc simple`, personality/LSDA,
  `.debug_frame`, and DWARF 5 line tables (see above).
