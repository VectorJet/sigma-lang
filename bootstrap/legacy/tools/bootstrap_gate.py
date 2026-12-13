#!/usr/bin/env python3
"""bootstrap_gate.py — the per-module gate for the Sigma rewrite of sigc.

Compiles the whole corpus with the frozen seed compiler (build/seed/sigc,
stage0) and with the candidate (build/sigc), interleaved file by file so both
see the same machine load, and requires:

  1. identical output for every file: the emitted .s, stdout, stderr and
     exit code (build/ast.bin is a raw dump holding ASLR-dependent pointers,
     so it is not compared);
  2. candidate wall time <= --max-ratio x seed wall time (median over
     --passes full-corpus passes), both over the whole corpus and over the
     large inputs alone (the compiler's own modules — per-file time on the
     small tests is mostly process startup, which would hide a slow port).

Corpus: tests/**/*.sig, programs/test-programs/*.sig, and the compiler's own
modules (seed/*.sig and sigc/*.sig, compiled with --object).

Compiles run sequentially from the repo root: sigc writes build/ast.bin, so
parallel runs would race on it.

Also runs tools/bench/driver_cases.sh (driver edge cases off the corpus path).

usage: tools/bootstrap_gate.py [--passes N] [--max-ratio R] [--suite]
                               [--seed PATH] [--sigc PATH]
  --suite  also run run_all_tests.py afterwards (must report 0 failures)
exit 0 = all gates pass, 1 = any failure
"""
import argparse
import glob
import os
import statistics
import subprocess
import sys
import time

ap = argparse.ArgumentParser()
ap.add_argument('--passes', type=int, default=3)
ap.add_argument('--max-ratio', type=float, default=1.10)
ap.add_argument('--suite', action='store_true')
ap.add_argument('--seed', default='build/seed/sigc')
ap.add_argument('--sigc', default='build/sigc')
args = ap.parse_args()

OUT = 'build/gate'
os.makedirs(OUT, exist_ok=True)

corpus = sorted(glob.glob('tests/**/*.sig', recursive=True))
corpus += sorted(glob.glob('programs/test-programs/*.sig'))
modules = sorted(glob.glob('seed/*.sig')) + sorted(glob.glob('sigc/*.sig'))
jobs = [(f, False) for f in corpus] + [(f, True) for f in modules]


def compile_one(sigc, src, obj, tag):
    """-> (elapsed seconds, comparable result tuple)"""
    out_s = f'{OUT}/{tag}.s'
    if os.path.exists(out_s):
        os.remove(out_s)
    cmd = [sigc, src, '-o', out_s] + (['--object'] if obj else [])
    t0 = time.perf_counter()
    r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True,
                       timeout=60)
    dt = time.perf_counter() - t0

    def slurp(p):
        try:
            with open(p, 'rb') as f:
                return f.read()
        except FileNotFoundError:
            return None
    return dt, (r.returncode, r.stdout, r.stderr, slurp(out_s))


FIELDS = ('exit code', 'stdout', 'stderr', '.s output')
diffs = []
seed_times, cand_times = [], []
seed_big, cand_big = [], []
for p in range(args.passes):
    ts = tc = bs = bc = 0.0
    for src, obj in jobs:
        a_dt, a = compile_one(args.seed, src, obj, 'seed')
        b_dt, b = compile_one(args.sigc, src, obj, 'cand')
        ts += a_dt
        tc += b_dt
        if obj:
            bs += a_dt
            bc += b_dt
        if p == 0 and a != b:
            bad = [n for n, x, y in zip(FIELDS, a, b) if x != y]
            diffs.append((src, bad))
            if a[3] != b[3] and a[3] is not None and b[3] is not None:
                base = src.replace('/', '__')
                for tag, res in (('seed', a), ('cand', b)):
                    with open(f'{OUT}/{base}.{tag}.s', 'wb') as f:
                        f.write(res[3])
    seed_times.append(ts)
    cand_times.append(tc)
    seed_big.append(bs)
    cand_big.append(bc)
    print(f'pass {p + 1}/{args.passes}: seed {ts:.2f}s  candidate {tc:.2f}s',
          flush=True)

ok = True
print(f'\n{len(jobs)} files compiled per pass')
if diffs:
    ok = False
    print(f'OUTPUT: {len(diffs)} files differ (first 40; differing .s saved '
          f'under {OUT}/):')
    for src, bad in diffs[:40]:
        print(f'  {src}: {", ".join(bad)}')
else:
    print('OUTPUT: identical on every file')

for label, st, ct in (('corpus', seed_times, cand_times),
                      ('large inputs', seed_big, cand_big)):
    ms, mc = statistics.median(st), statistics.median(ct)
    ratio = mc / ms
    verdict = 'ok' if ratio <= args.max_ratio else 'TOO SLOW'
    print(f'SPEED ({label}): seed {ms:.2f}s  candidate {mc:.2f}s  '
          f'ratio {ratio:.3f} (limit {args.max_ratio:.2f}) {verdict}')
    if ratio > args.max_ratio:
        ok = False

r = subprocess.run(['tools/bench/driver_cases.sh', args.seed, args.sigc],
                   capture_output=True, text=True)
summary = [ln for ln in r.stdout.splitlines() if ln.startswith('driver cases=')]
print('DRIVER:', summary[-1] if summary else '(no summary line)')
if r.returncode != 0:
    ok = False
    print('\n'.join(ln for ln in r.stdout.splitlines() if not ln.startswith('  same')))

if args.suite:
    r = subprocess.run([sys.executable, 'run_all_tests.py'],
                       capture_output=True, text=True)
    tail = [ln for ln in r.stdout.splitlines() if 'Total Passed' in ln]
    print('SUITE:', tail[-1] if tail else '(no summary line)')
    if r.returncode != 0 or not tail or 'Total Failed: 0' not in tail[-1]:
        ok = False

print('\nGATE:', 'PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
