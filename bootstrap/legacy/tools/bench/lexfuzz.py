#!/usr/bin/env python3
"""lexfuzz.py <dir> <cases> <seed> [a.bench] [b.bench]

Differential fuzz of two lexbench binaries (default build/lexbench_seed vs
build/lexbench_sigma): random byte streams built from lexer-relevant pieces
(escapes, comments, operators, control bytes, UTF-8, keywords) must give
identical token streams and error records. Failing inputs are kept in <dir>.
"""
import os
import random
import subprocess
import sys

D, N, seed = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
A = sys.argv[4] if len(sys.argv) > 4 else './build/lexbench_seed'
B = sys.argv[5] if len(sys.argv) > 5 else './build/lexbench_sigma'
os.makedirs(D, exist_ok=True)
rnd = random.Random(seed)
pieces = [b'"', b'\\', b'\\x', b'\\n', b'\\q', b'/*', b'*/', b'//', b'\n', b'*',
          b'/', b'<<=', b'>>=', b'<<', b'>>', b'->', b'::', b'..', b'&&', b'||',
          b'&=', b'|=', b'^=', b'=', b'!', b'<', b'>', b'+=', b'-=', b'#', b'`',
          b'\x01', b'\x7f', b'\x00', b'\xe2\x86\x92', b'\xe2\x88\x9e', b'\xff',
          b' ', b'    ', b'\t', b'\r', b'declare', b'func', b'op', b'if', b'elif',
          b'matrix', b'private', b'extern', b'declares', b'x', b'Af', b'0', b'9',
          b'123456789012345678901234', b'a1', b'_', b'[', b']', b'{', b'}', b'@',
          b':', b'// a comment longer than one qword\n']
bad = 0
for i in range(N):
    data = b''.join(rnd.choice(pieces) for _ in range(rnd.randint(0, 60)))
    p = os.path.join(D, f'f{seed}_{i}.bin')
    with open(p, 'wb') as f:
        f.write(data)
    a = subprocess.run([A, p], capture_output=True, text=True).stdout.split(' ', 1)[1]
    b = subprocess.run([B, p], capture_output=True, text=True).stdout.split(' ', 1)[1]
    if a != b:
        bad += 1
        print('DIFF', p, a.strip(), '|', b.strip())
    else:
        os.remove(p)
print(f'seed={seed} cases={N} diffs={bad}')
sys.exit(1 if bad else 0)
