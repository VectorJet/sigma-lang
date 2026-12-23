#!/usr/bin/env python3
"""sig cc vs clang on llvm-test-suite C benchmarks (Single/MultiSource).

Setup (once):
  refs/llvm-test-suite  sparse clone (SingleSource MultiSource tools cmake litsupport)
  build/llvm-ts-meta    cmake -G Ninja, clang-19 -O3 (Release), compile_commands on;
                        `ninja <C benchmark targets>` there builds the clangO3 binaries
                        and the reference_output / input symlinks.
Usage:
  python3 bench/harness/llvm/llvm_bench.py [--filter RE] [--runs N] [--cores 4,5,6,7]
         [--build-only] [--compilers sigcc,clangO3] [--reuse-clang] [--json out.json] [--cycles]
"""
import argparse, json, math, os, queue, re, shlex, subprocess, threading, time
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..'))
META = os.path.join(ROOT, 'build', 'llvm-ts-meta')
RUNS = os.path.join(ROOT, 'build', 'llvm-bench-runs')
SIG = os.environ.get('SIG', os.path.join(ROOT, 'build', 'sig'))
CLANG = os.environ.get('CLANG', '/usr/bin/clang-19')
DROP = {'-w', '-Werror=date-time', '-Wno-implicit-int', '-fno-strict-aliasing'}


def targets():
    """C executables from build.ninja: name -> dict(exe, objs, libs, dir)."""
    out, cur = {}, None
    for line in open(os.path.join(META, 'build.ninja')):
        m = re.match(r'build (\S+): C_EXECUTABLE_LINKER__\S+ ([^|]*)', line)
        if m:
            exe = m.group(1)
            if '/Benchmarks/' not in exe:
                cur = None
                continue
            cur = {'exe': exe, 'objs': m.group(2).split(), 'libs': '', 'lflags': ''}
            out[exe] = cur
        elif cur is not None and line.startswith('  LINK_LIBRARIES = '):
            cur['libs'] = line.split('=', 1)[1].strip()
        elif cur is not None and line.startswith('  LINK_FLAGS = '):
            fl = shlex.split(line.split('=', 1)[1])
            keep, i = [], 0
            while i < len(fl):
                if fl[i] == '-Xlinker' and i + 1 < len(fl) and fl[i + 1].startswith('--dependency-file'):
                    i += 2
                    continue
                keep.append(fl[i]); i += 1
            cur['lflags'] = ' '.join(shlex.quote(x) for x in keep)
        elif not line.startswith('  '):
            cur = None
    return out


def compile_cmds():
    cc = {}
    for e in json.load(open(os.path.join(META, 'compile_commands.json'))):
        args = shlex.split(e['command'])
        if args[0].endswith('/timeit'):
            args = args[args.index('--summary') + 2:]
        cc[e['output']] = (args, e['file'])
    return cc


def sig_args(args, src, obj, opt):
    out, i = [SIG, 'cc'], 1
    while i < len(args):
        a = args[i]
        if a == '-o' or a == '-c':
            i += 2 if a == '-o' else 1
            continue
        if a in DROP or a.startswith('-Werror') or a.startswith('-O') or a == src:
            i += 1
            continue
        out.append(a); i += 1
    return out + [opt, '-c', src, '-o', obj]


def clang_args(args, src, obj, opt):
    out = [CLANG] + [a for a in args[1:] if not a.startswith('-O')]
    j = out.index('-o'); out[j + 1] = obj
    return out[:1] + [opt] + out[1:]


def run_cmd(cmd, cwd, timeout):
    """Run cmd; return (rc, wall seconds, output). rc -999: timed out."""
    t = time.time()
    p = subprocess.Popen(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        o, _ = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        p.kill()
        o, _ = p.communicate()
        return -999, time.time() - t, o
    return p.returncode, time.time() - t, o


def build(t, comp, cc, opt_sig, opt_clang, timeout=600):
    """Build target t with comp. Returns (ok, compile_wall, log)."""
    outdir = os.path.join(RUNS, comp)
    exe = os.path.join(outdir, t['exe'])
    os.makedirs(os.path.dirname(exe), exist_ok=True)
    objs, wall, log = [], 0.0, b''
    for o in t['objs']:
        if o not in cc:
            return False, wall, ('no compile command for ' + o).encode()
        args, src = cc[o]
        obj = os.path.join(outdir, o)
        os.makedirs(os.path.dirname(obj), exist_ok=True)
        cmd = sig_args(args, src, obj, opt_sig) if comp == 'sigcc' else clang_args(args, src, obj, opt_clang[comp])
        rc, w, out = run_cmd(cmd, META, timeout)
        wall += w
        if rc != 0:
            return False, wall, b' '.join(x.encode() for x in cmd) + b'\n' + out
        objs.append(obj)
    link = ['cc', '-no-pie', '-o', exe] + objs + shlex.split(t['lflags']) + shlex.split(t['libs'])
    rc, w, out = run_cmd(link, META, timeout)
    if rc != 0:
        return False, wall, b'link: ' + out
    return True, wall, log


def parse_test(t):
    path = os.path.join(META, t['exe'] + '.test')
    runs, verifies, prepares = [], [], []
    for line in open(path):
        if line.startswith('RUN:'):
            runs.append(line[4:].strip())
        elif line.startswith('VERIFY:'):
            verifies.append(line[7:].strip())
        elif line.startswith('PREPARE:'):
            prepares.append(line[8:].strip())
    return runs, verifies, prepares


USE_CYCLES = False


def read_cycles(path):
    """user cycles of a perf stat -x, file, in G: steadier than wall time on a loaded box"""
    for line in open(path):
        f = line.split(',')
        if len(f) > 2 and 'cycles' in line and f[0].isdigit():
            return int(f[0]) / 1e9
    raise SystemExit('no cycle count in ' + path)


def run_target(t, comp, core, timeout, nruns):
    """Run + verify. Returns (status, best time)."""
    srcdir = os.path.dirname(os.path.join(META, t['exe']))
    name = os.path.basename(t['exe'])
    exe = os.path.join(RUNS, comp, t['exe'])
    runs, verifies, prepares = parse_test(t)
    outf = os.path.join(RUNS, comp, t['exe'] + '.out')
    os.makedirs(os.path.join(srcdir, 'Output'), exist_ok=True)

    def subst(s):
        s = s.replace('%S/' + name + ' ', exe + ' ').replace('%S/' + name + '\n', exe)
        if s.endswith('%S/' + name):
            s = s[:-len('%S/' + name)] + exe
        return s.replace('%S', srcdir).replace('%b', os.path.join(META, 'tools')).replace('%o', outf)

    for p in prepares:
        subprocess.run(subst(p), shell=True, cwd=srcdir)
    best = None
    for k in range(nruns + 1):  # first run is warmup + verified output
        data, total = b'', 0.0
        for r in runs:
            cmd = subst(r)
            pre = 'taskset -c %d ' % core if core is not None else ''
            # the cd is the first part; pin the program only
            parts = cmd.split(';', 1)
            pre += 'perf stat -x, -e cycles:u -o %s ' % (outf + '.perf') if USE_CYCLES else ''
            cmd = parts[0] + ';' + pre + parts[1] if len(parts) == 2 else pre + cmd
            t0 = time.time()
            try:
                # some programs read stdin: an open one that nobody writes to hangs them
                p = subprocess.run(cmd, shell=True, cwd=srcdir, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, timeout=timeout)
            except subprocess.TimeoutExpired:
                return 'timeout', None
            total += read_cycles(outf + '.perf') if USE_CYCLES else time.time() - t0
            data += p.stdout + b'exit %d\n' % p.returncode
        if k == 0:
            open(outf, 'wb').write(data)
            for v in verifies:
                if subprocess.run(subst(v), shell=True, cwd=srcdir, stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL).returncode != 0:
                    return 'fail', total
            if nruns == 0:
                best = total
        else:
            best = total if best is None else min(best, total)
    return 'ok', best


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--filter', default='')
    ap.add_argument('--runs', type=int, default=1)
    ap.add_argument('--cores', default='7')
    ap.add_argument('--jobs', type=int, default=4, help='parallel builds (cores 0-3)')
    ap.add_argument('--build-only', action='store_true')
    ap.add_argument('--compilers', default='sigcc,clangO3')
    ap.add_argument('--reuse-clang', action='store_true')
    ap.add_argument('--run-timeout', type=int, default=600)
    ap.add_argument('--sig-opt', default='-O2')
    ap.add_argument('--json')
    ap.add_argument('--cycles', action='store_true', help='compare user cycles (perf stat, in G), not wall time')
    a = ap.parse_args()
    global USE_CYCLES
    USE_CYCLES = a.cycles
    comps = a.compilers.split(',')
    opt_clang = {'clangO2': '-O2', 'clangO3': '-O3'}
    ts = [t for k, t in sorted(targets().items()) if re.search(a.filter, k)]
    cc = compile_cmds()
    cores = [int(c) for c in a.cores.split(',')]
    print('Selected %d C targets, compilers=%s, cores=%s' % (len(ts), comps, cores), flush=True)

    res = {t['exe']: {} for t in ts}
    jobs = []
    for t in ts:
        for c in comps:
            if c != 'sigcc' and a.reuse_clang and os.path.exists(os.path.join(RUNS, c, t['exe'])):
                res[t['exe']][c] = {'build': True, 'cwall': 0}
                continue
            jobs.append((t, c))
    cwall = {c: 0.0 for c in comps}

    def bjob(tc):
        t, c = tc
        ok, w, log = build(t, c, cc, a.sig_opt, opt_clang)
        return t, c, ok, w, log

    os.sched_setaffinity(0, {0, 1, 2, 3})
    with ThreadPoolExecutor(a.jobs) as ex:
        for t, c, ok, w, log in ex.map(bjob, jobs):
            res[t['exe']][c] = {'build': ok, 'cwall': w}
            cwall[c] += w
            if not ok:
                print('BUILD FAIL %s %s\n%s' % (c, t['exe'], log.decode(errors='replace')[-1500:]), flush=True)
    for c in comps:
        nb = sum(1 for r in res.values() if r[c]['build'])
        print('%s: %d/%d built, compile wall %.1f s' % (c, nb, len(ts), cwall[c]), flush=True)
    if a.build_only:
        return

    os.sched_setaffinity(0, set(range(os.cpu_count())))

    # one target per core at a time; all compilers of a target on its core
    q = queue.Queue()
    for it in enumerate(ts):
        q.put(it)
    lock = threading.Lock()

    def worker(core):
        while True:
            try:
                i, t = q.get_nowait()
            except queue.Empty:
                return
            line = {}
            for c in comps:
                if not res[t['exe']][c]['build']:
                    line[c] = ('nobuild', None); continue
                line[c] = run_target(t, c, core, a.run_timeout, a.runs)
            with lock:
                for c in comps:
                    res[t['exe']][c]['status'], res[t['exe']][c]['time'] = line[c]
                s = '  '.join('%s %s %s' % (c, line[c][0], '%.3f' % line[c][1] if line[c][1] is not None else '-') for c in comps)
                rt = ''
                if 'sigcc' in comps and len(comps) > 1:
                    o = [c for c in comps if c != 'sigcc'][-1]
                    x, y = line['sigcc'], line[o]
                    if x[0] == 'ok' and y[0] == 'ok' and y[1] > 0:
                        rt = '  %.2fx' % (x[1] / y[1])
                print('%-70s %s%s' % (t['exe'], s, rt), flush=True)
    th = [threading.Thread(target=worker, args=(c,)) for c in cores]
    for x in th: x.start()
    for x in th: x.join()

    if 'sigcc' in comps:
        for o in comps:
            if o == 'sigcc':
                continue
            rs = [r['sigcc']['time'] / r[o]['time'] for r in res.values()
                  if r['sigcc'].get('status') == 'ok' and r[o].get('status') == 'ok'
                  and r[o]['time'] and r[o]['time'] > 0.01 and r['sigcc']['time'] > 0]
            if rs:
                g = math.exp(sum(math.log(x) for x in rs) / len(rs))
                print('geomean sigcc/%s: %.3fx over %d targets' % (o, g, len(rs)))
        nv = sum(1 for r in res.values() if all(r[c].get('status') == 'ok' for c in comps))
        print('verified on all: %d/%d' % (nv, len(ts)))
    if a.json:
        json.dump(res, open(a.json, 'w'), indent=1)


if __name__ == '__main__':
    main()
