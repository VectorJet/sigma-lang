#!/usr/bin/env python3
"""Generate sigma/lexer.sig from sigma/lexer.s (one-time port tool).

Emitted-stream layout (what sigc --object turns the .sig into), matching
the reference lexer.o's ld-visible contributions:

  section .bss            ; sigc wrapper (empty)
  global lex_file         ; sigc auto-exports the two op labels (binding
  global is_word_token    ; directives only; the reference also has them)
  section .text
  lex_file:               ; sigc's op label — same name/value/section as the
                          ; reference's lex_file (first .text label, .text+0)
  %line 0 sigma/lexer.s
  <op1 body: source lines 1..1152 — the global list, %include (ZK_* equ),
   equ block, .data tables, .bss vars, `section .text`, the local %macro,
   and lex_file's code through its own ret>
  };                      ; body ends bare ret -> ret-skip fires, no extras

  is_word_token:          ; sigc's op label at .text+0xe1e (end of lex_file)
  %line 1165 sigma/lexer.s
  <op2 body: source lines 1166..1198 — is_word_token INCLUDING its final
   ret, so the body ends bare and the ret-append is skipped>
  };

Compatibility transforms (all preserve the reference's bytes exactly):
  1. `cmp al, '{'`/`'}'` -> immediates 123/125: a bare `}` would terminate
     the @asm token-span capture.
  2. NASM `;` comments -> `//` (write_asm_block maps `//` back to `; `);
     only outside string literals.
  3. `lex_file:` (line 323) and `is_word_token:` (1165) are blanked/omitted:
     sigc injects those exact labels at the same .text addresses.
  4. `.loop`-style local labels get full scoped names (`lex_file.loop`),
     because sigc's wrapper streams the .data/.bss labels between the op
     label and the code, which would otherwise hijack NASM's implicit
     local-label prefix (lex_err_col.loop instead of lex_file.loop).
     Full names resolve to the same bytes the reference emitted.
  5. The %macro lex_overflow_flag expansion is INLINED at each use site:
     nasm numbers %%labels from a counter fed by global/section/struc/
     endstruc/align directives PLUS prior expansions; sigc's wrapper adds
     4 such events, which would shift the ..@N.already names by 4
     (..@21..24 instead of ..@17..20 — those names ship in the final
     binary's symtab). Inlining with hand-assigned literal labels
     ..@17..20 reproduces the reference names exactly.
  6. %line anchors: nasm credits the %line directive's own line as N (and
     increments from there), so anchors are one less than the first mapped
     line. Expansion bytes belong to the macro DEFINITION lines (312..320),
     not the caller line, so each inlined line gets its own anchor into the
     def context, with a resume anchor restoring the caller's line.

`nasm ... sigma/lexer.s` (the literal path, from the repo root) keeps the
FILE symbol and DW_AT_comp_dir equal to the reference build.
"""
import re
import sys
import subprocess

SRC = sys.argv[1] if len(sys.argv) > 1 else 'sigma/lexer.s'
DST = sys.argv[2] if len(sys.argv) > 2 else 'sigma/lexer.sig'
REF_O = sys.argv[3] if len(sys.argv) > 3 else 'build/objects/lexer.o'

lines = open(SRC).read().split('\n')      # exact bytes incl. blank lines
def L(n):                                 # 1-based access
    return lines[n - 1]

# ── 1. brace char literals -> decimal immediates (capture safety) ──────────
lines = [ln.replace("cmp al, '{'", "cmp al, 123")
           .replace("cmp al, '}'", "cmp al, 125") for ln in lines]

# ── 2. `;` -> `// ` outside string literals (write_asm_block maps it back) ─
def de_semicolon(line: str) -> str:
    out, in_s, in_d = [], False, False
    i = 0
    while i < len(line):
        c = line[i]
        if in_s:
            if c == "'":
                in_s = False
        elif in_d:
            if c == '"':
                in_d = False
        elif c == "'":
            in_s = True
        elif c == '"':
            in_d = True
        elif c == ';':
            out.append('//')
            out.append(line[i + 1:])
            break
        out.append(c)
        i += 1
    return ''.join(out)

lines = [de_semicolon(ln) for ln in lines]

# ── 3. blank the `lex_file:` label line (sigc injects it before the body) ──
if L(323).strip() != 'lex_file:':
    sys.exit(f"line 323: expected 'lex_file:', found {L(323)!r}")
lines[322] = ''                           # empty keeps the file mapping simple

# ── 4. scope local labels explicitly (see transform 4 above) ───────────────
known = set()
for out in subprocess.run(['nm', REF_O], capture_output=True,
                          text=True).stdout.splitlines():
    parts = out.split()
    if len(parts) >= 3 and '.' in parts[-1]:
        sym = parts[-1]
        head, tail = sym.split('.', 1)
        if head in ('lex_file', 'is_word_token') and not sym.startswith('..@'):
            known.add((head, tail))

def scope_locals(text_range: list, prefix: str) -> list:
    tails = {t for h, t in known if h == prefix}
    pat = re.compile(r'(?<![\w.])\.([a-z_][a-z_0-9]*)(?![\w.])')
    return [pat.sub(lambda m: f'{prefix}.{m.group(1)}'
                    if m.group(1) in tails else m.group(0), ln)
            for ln in text_range]

lines[305:1152] = scope_locals(lines[305:1152], 'lex_file')
lines[1165:1197] = scope_locals(lines[1165:1197], 'is_word_token')

# sanity guards on the structural anchors (original numbering)
checks = [(306, 'section .text'), (1152, 'ret'), (1165, 'is_word_token:'),
          (1166, 'push rbx'), (1198, 'ret')]
for n, expect in checks:
    got = L(n).strip()
    if got != expect and not got.startswith(expect.strip()):
        sys.exit(f'line {n}: expected {expect!r}, found {L(n)!r}')

# ── 5. un-macro lex_overflow_flag (see transform 5/6 above) ────────────────
DEF = 311                                 # %macro lex_overflow_flag 0
if L(DEF).strip() != '%macro lex_overflow_flag 0':
    sys.exit(f"line {DEF}: expected macro definition, found {L(DEF)!r}")
if L(321).strip() != '%endmacro':
    sys.exit(f"line 321: expected %endmacro, found {L(321)!r}")
macro_body = lines[311:320]               # source lines 312..320 (9 lines)
if len(macro_body) != 9:
    sys.exit('unexpected macro body length')

use_sites = [453, 506, 854, 1065]
for n in use_sites:
    if L(n).strip() != 'lex_overflow_flag':
        sys.exit(f"line {n}: expected macro use, found {L(n)!r}")

out_lines = []
idx_of = {}                               # original line n -> new 0-based index
site_iter = iter(use_sites + [None])      # None sentinel = remaining lines
next_site = next(site_iter)
for n in range(1, len(lines) + 1):
    idx_of[n] = len(out_lines)
    if next_site is not None and n == next_site:
        # label numbers: expansion #k (source order) = 17 + k
        label = f'..@{17 + use_sites.index(n)}.already'
        body = [ln.replace('%%already', label) for ln in macro_body]
        block = []
        for k, ln in enumerate(body):
            block.append(f'%line {DEF + k} sigma/lexer.s')  # directive self-credits; line -> 311+k
            block.append(ln)
        block.append(f'%line {n} sigma/lexer.s')   # resume: next -> n+1
        out_lines.extend(block)
        next_site = next(site_iter)
    else:
        out_lines.append(L(n))
lines = out_lines

# ── 6. slice the two op bodies by recorded boundaries ──────────────────────
# layout: op1 = source 1..1152, op2 = source 1166..1198
body1 = '\n'.join(lines[0:idx_of[1153]])
body2 = '\n'.join(lines[idx_of[1166]:idx_of[1199]])

# slice-boundary guards on the spliced list
if lines[idx_of[1152]].strip() != 'ret':
    sys.exit(f"index of source 1152: expected lex_file's ret, "
             f"found {lines[idx_of[1152]]!r}")
if lines[idx_of[1198]].strip() != 'ret':
    sys.exit(f"index of source 1198: expected is_word_token's ret, "
             f"found {lines[idx_of[1198]]!r}")

sig = (
    '// sigma/lexer.sig — the bootstrap lexer, ported from sigma/lexer.s.\n'
    '// Generated by tools/gen_lexer_sig.py (one-time mechanical port; the\n'
    '// stream layout and all compatibility transforms are documented in\n'
    "// that tool's header comment).\n"
    '\n'
    'declare op[lex_file] = @asm {\n'
    '%line 0 sigma/lexer.s\n'
    + body1 + '\n'
    '};\n'
    '\n'
    'declare op[is_word_token] = @asm {\n'
    '%line 1165 sigma/lexer.s\n'
    + body2 + '\n'
    '};\n'
)
open(DST, 'w').write(sig)
print(f'wrote {DST}: body1 {len(body1.splitlines())} lines, '
      f'body2 {len(body2.splitlines())} lines')
