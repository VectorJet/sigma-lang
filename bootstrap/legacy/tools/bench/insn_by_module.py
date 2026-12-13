#!/usr/bin/env python3
"""insn_by_module.py <sigc> <stage dir> <file.sig> — instructions qemu
translates per module for one compile (qemu -d in_asm logs every
translated block once). Under qemu-user this tracks the cost of code that
runs once, which dominates small compiles. <stage dir> holds the module
objects the binary was linked from (build/seed, build/stage2)."""
import bisect
import re
import subprocess
import sys

sigc, stage, src = sys.argv[1:4]
log = 'build/tmp/insn.log'
subprocess.run(['qemu-x86_64', '-d', 'in_asm', '-D', log, sigc, src,
                '-o', 'build/tmp/insn.s'], capture_output=True)
syms = []
for l in subprocess.run(['nm', '-n', sigc], capture_output=True,
                        text=True).stdout.splitlines():
    p = l.split()
    if len(p) == 3 and p[1] in 'tT':
        syms.append((int(p[0], 16), p[2]))
owner = {}
for m in ['main', 'lexer', 'parser', 'semantic', 'codegen',
          'zork_error_handlers', 'toml', 'test_mode']:
    obj = f'{stage}/{m}.o' if m in ('main', 'lexer', 'parser', 'semantic',
                                     'codegen') else f'build/objects/{m}.o'
    for l in subprocess.run(['nm', obj], capture_output=True,
                            text=True).stdout.splitlines():
        p = l.split()
        if len(p) == 3 and p[1] in 'tT':
            owner.setdefault(p[2], m)
addrs = [a for a, _ in syms]
count = {}
for l in open(log):
    if re.match(r'^0x[0-9a-f]+:', l):
        pc = int(l.split(':')[0], 16)
        i = bisect.bisect_right(addrs, pc) - 1
        m = owner.get(syms[i][1], 'other') if i >= 0 else 'other'
        count[m] = count.get(m, 0) + 1
for m, c in sorted(count.items(), key=lambda kv: -kv[1]):
    print(f'{m:22s} {c}')
print(f'{"total":22s} {sum(count.values())}')
