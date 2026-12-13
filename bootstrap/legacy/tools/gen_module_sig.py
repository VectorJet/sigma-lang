#!/usr/bin/env python3
"""Generate sigma/<module>.sig from sigma/<module>.s (one-time port tool).

Generalizes tools/gen_lexer_sig.py to the remaining bootstrap modules
(main, parser, semantic, codegen). None of them use %%-local macro labels,
so the whole module is carried by a single top-level @asm op whose name is
the module's first .text label (the label at .text+0):

  section .bss            ; sigc wrapper (empty)
  global <entry>          ; sigc auto-export (the reference has it global)
  section .text
  <entry>:                ; sigc's op label: same name/value/section as the
                          ; reference's first .text label
  %line 0 sigma/<module>.s
  <body: source lines 1..N, <entry>: line blanked>
  };                      ; body ends with a bare ret -> no ret appended

Compatibility transforms (all preserve the reference's bytes exactly):
  0. `%include "sigma/ast.s"` is expanded in place: `%line 0 sigma/ast.s`,
     the ast.s text, then `%line <n> sigma/<module>.s` to resume after the
     include line — the same line attribution nasm's %include gives. ast.s
     is equ-only (no bytes, no line-table rows), so its ABS symbols keep
     their order and the .sig ports need no separate ast file.
  1. NASM `;` comments -> `//` outside string literals (write_asm_block
     maps `//` back to `; `).
  2. The `<entry>:` line is blanked (sigc injects that exact label at the
     same .text address); blank keeps the %line mapping one-to-one.
  3. `.local` labels between <entry> and the next non-local label get full
     scoped names (`<entry>.local`): sigc's op label precedes the module's
     .data/.bss labels, which would otherwise capture NASM's implicit
     local-label prefix.
  4. The four shared fail-label names (L_bounds_check_fail, ...) are split
     inside string literals (`"..L_", "bounds_check_fail.."` — same db
     bytes) and broken up in comments: sigc's --object mode scans @asm
     bodies for them and would otherwise append the shared fail blocks.
  5. A module whose source does not end in a bare `ret` (semantic.s ends in
     a .text data label) gets a trailing `%define ret` / `ret` pair: the
     body then ends bare (sigc skips its ret-append) and the final `ret`
     expands to nothing, so no byte is added.

`nasm ... sigma/<module>.s` (the literal path, from the repo root) keeps the
FILE symbol and DW_AT_comp_dir equal to the reference build.

Weak-alias mode (`--weak-alias <name>`, used for semantic.s, whose first
.text label sem_type_alloc is LOCAL): sigc exports every op label, so an op
named after that label would turn it global and change the final binary's
symtab. Instead the op is named after a strong global defined in an object
EARLIER in the link order (main.o's _start) and the body opens with
`global <name>:weak`: ld keeps the strong definition and drops the weak
duplicate. The module's own first label stays in the body unchanged (no
blanking, no local scoping needed), so its symbol keeps its local binding
and its original symtab position.

usage: gen_module_sig.py <module> [--weak-alias <name>]
       (reads sigma/<module>.s, writes sigma/<module>.sig)

The handwritten sources were removed once every module was ported; to
re-run, restore them first: git checkout 4505d1b -- sigma/<module>.s sigma/ast.s
"""
import re
import sys

MOD = sys.argv[1]
WEAK = sys.argv[3] if len(sys.argv) > 3 and sys.argv[2] == '--weak-alias' \
    else None
SRC = f'sigma/{MOD}.s'
DST = f'sigma/{MOD}.sig'

lines = open(SRC).read().split('\n')      # exact bytes incl. blank lines
if lines and lines[-1] == '':
    lines.pop()                           # trailing newline

# ── 0. inline %include "sigma/ast.s" (see transform 0 above) ───────────────
AST = open('sigma/ast.s').read().split('\n')
if AST and AST[-1] == '':
    AST.pop()
inlined = []
for n, ln in enumerate(lines, 1):
    if ln.strip().startswith('%include "sigma/ast.s"'):
        inlined.append('%line 0 sigma/ast.s')       # next line -> ast.s:1
        inlined += AST
        inlined.append(f'%line {n} sigma/{MOD}.s')  # resume: next -> n+1
    else:
        inlined.append(ln)
lines = inlined

NEEDLES = ('L_bounds_check_fail', 'L_null_deref_fail', 'L_null_value_fail',
           'L_neg_len_fail')


def split_code_comment(line):
    """-> (code, comment-or-None) splitting at the first `;` outside quotes."""
    q = None
    for i, c in enumerate(line):
        if q:
            if c == q:
                q = None
        elif c in '\'"`':
            q = c
        elif c == ';':
            return line[:i], line[i + 1:]
    return line, None


def split_needles_in_strings(code):
    """Break needle names inside "..." literals into two adjacent strings."""
    out, i = [], 0
    while i < len(code):
        c = code[i]
        if c in '\'"`':
            j = code.index(c, i + 1)
            s = code[i + 1:j]
            for n in NEEDLES:
                s = s.replace(n, f'L_{c}, {c}{n[2:]}')
            lit = c + s + c
            # a `\` + char Sigma's lexer can't decode -> decimal 92 + rest
            m = re.fullmatch(r'"\\([^ntr0\\"x].*)"', lit)
            if m:
                lit = f'92, "{m.group(1)}"'
            out.append(lit)
            i = j + 1
        else:
            out.append(c)
            i += 1
    return ''.join(out)


# ── 1/4. comments and needles ──────────────────────────────────────────────
for k, ln in enumerate(lines):
    code, com = split_code_comment(ln)
    code = split_needles_in_strings(code)
    for n in NEEDLES:
        if n in code:
            sys.exit(f'line {k + 1}: needle {n} outside a string: {ln!r}')
    if com is not None:
        for n in NEEDLES:
            com = com.replace(n, 'L_' + n[2:].replace('_fail', ' fail'))
        if '//' in com:
            com = com.replace('//', '/ /')
    if '//' in code:
        sys.exit(f'line {k + 1}: // in code (would become "; "): {ln!r}')
    if com is not None:
        code = code + '//' + com
    lines[k] = code

# ── 2. locate and blank the entry label ────────────────────────────────────
NONLOCAL = re.compile(
    r'^\s*([A-Za-z_][\w]*)(:|\s+(db|dw|dd|dq|dt|resb|resw|resd|resq|times|'
    r'equ|istruc)\b)')
sect = None
entry_idx = None
for k, ln in enumerate(lines):
    m = re.match(r'^\s*section\s+(\S+)', ln)
    if m:
        sect = m.group(1)
        continue
    if sect == '.text':
        m = re.match(r'^\s*([A-Za-z_]\w*):\s*(//.*)?$', ln)
        if m:
            entry_idx = k
            break
        code = ln.split('//')[0].strip()
        if code and not code.startswith(('%', 'extern', 'global')) \
                and not re.match(r'^\w+\s+equ\b', code):
            sys.exit(f'line {k + 1}: code before the first .text label')
ENTRY = re.match(r'^\s*([A-Za-z_]\w*):', lines[entry_idx]).group(1)
if WEAK:
    end = entry_idx                       # keep the label; nothing to scope
else:
    lines[entry_idx] = ''
    end = next((k for k in range(entry_idx + 1, len(lines))
                if NONLOCAL.match(lines[k])), len(lines))

# ── 3. scope the entry's local labels ──────────────────────────────────────
local_defs = set()
for k in range(entry_idx + 1, end):
    m = re.match(r'^\s*\.([A-Za-z_]\w*)(:|\s)', lines[k])
    if m:
        local_defs.add(m.group(1))
pat = re.compile(r'(?<![\w.$])\.([A-Za-z_]\w*)(?![\w])')
for k in range(entry_idx + 1, end):
    code, sep, com = lines[k].partition('//')
    code = pat.sub(lambda m: f'{ENTRY}.{m.group(1)}'
                   if m.group(1) in local_defs else m.group(0), code)
    lines[k] = code + sep + com

# ── 5. bare-ret ending ─────────────────────────────────────────────────────
last = next(ln for ln in reversed(lines) if ln.strip())
if last.strip() != 'ret':
    lines += ['%define ret', 'ret']

body = '\n'.join(lines)
sig = (
    f'// sigma/{MOD}.sig — the bootstrap {MOD} module, ported from '
    f'sigma/{MOD}.s.\n'
    '// Generated by tools/gen_module_sig.py (one-time mechanical port; the\n'
    '// stream layout and all compatibility transforms are documented in\n'
    "// that tool's header comment).\n"
    '\n'
    f'declare op[{WEAK or ENTRY}] = @asm {{\n'
    + (f'global {WEAK}:weak\n' if WEAK else '') +
    f'%line 0 sigma/{MOD}.s\n'
    + body + '\n'
    '};\n'
)
open(DST, 'w').write(sig)
print(f'wrote {DST}: entry {ENTRY} (line {entry_idx + 1}), '
      f'{len(local_defs)} scoped locals, {len(lines)} body lines')
