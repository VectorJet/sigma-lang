#!/usr/bin/env python3
"""Sigma against C and Rust: CSV, sorting, unpacking, build times.

    python3 bench/versus/run.py [speed] [build] [--rounds N] [--core C]

From the repository root, after `make`. Needs gcc, clang, cargo, zlib and
libzstd with headers, gzip and zstd. Everything lands in build/versus.
Programs run one at a time on one core, in turns, so that a change of the
clock hits all of them; every answer is compared. See README.md there."""
import argparse
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
HERE, OUT = ROOT / "bench/versus", ROOT / "build/versus"
SIGC = ROOT / "build/sigc"
RUST = OUT / "rust/release"
UNPACK_BYTES = 12_000_000


def sh(*cmd, **kw):
    r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, **kw)
    if r.returncode:
        sys.exit(f"failed ({r.returncode}): {' '.join(map(str, cmd))}\n{r.stdout}{r.stderr}")
    return r.stdout


def together(cmds):
    ps = [(c, subprocess.Popen([str(x) for x in c], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True))
          for c in cmds]
    for c, p in ps:
        text = p.communicate()[0]
        if p.returncode:
            sys.exit(f"failed: {' '.join(map(str, c))}\n{text}")


def prepare():
    OUT.mkdir(parents=True, exist_ok=True)
    together([[cc, "-O2", "-o", OUT / f"{p}-{cc}", HERE / f"{p}.c", "-lz", "-lzstd"]
              for cc in ("gcc", "clang") for p in ("csv", "sort", "unpack")]
             + [["gcc", "-O2", "-o", OUT / "gen", HERE / "gen.c"]])
    together([[SIGC, "--whole", HERE / f"{p}.sig", "-O2", "-o", OUT / f"{p}-sigma"] for p in ("csv", "sort", "unpack")])
    sh("cargo", "build", "-q", "--release", "--manifest-path", HERE / "rust/Cargo.toml", "--target-dir", OUT / "rust")
    if not (OUT / "records.csv").exists():
        sh(OUT / "gen", OUT / "records.csv", 2000000)
    driver = next(pathlib.Path(sh("rustc", "--print", "sysroot").strip()).glob("lib/librustc_driver*.so"))
    tar = subprocess.run(["git", "archive", "--format=tar", "HEAD", "sigma"], cwd=ROOT, capture_output=True).stdout
    data = {"records": (OUT / "records.csv").open("rb").read(UNPACK_BYTES), "source": tar[:UNPACK_BYTES],
            "binary": driver.open("rb").read(UNPACK_BYTES)}
    for name, d in data.items():
        (OUT / f"{name}.bin").write_bytes(d)
    together([["gzip", "-6", "-kf", OUT / f"{n}.bin"] for n in data]
             + [["zstd", "-q", "-3", "-f", OUT / f"{n}.bin", "-o", OUT / f"{n}.bin.zst"] for n in data])


def cases():
    """(task, who, argv); the first `who` of a task is what the rest are divided by"""
    csv, sort = OUT / "records.csv", 1000000
    r = [("csv, same parser", "C gcc", [OUT / "csv-gcc", csv]),
         ("csv, same parser", "C clang", [OUT / "csv-clang", csv]),
         ("csv, same parser", "Rust", [RUST / "csv", "own", csv]),
         ("csv, same parser", "Sigma", [OUT / "csv-sigma", "own", csv]),
         ("csv, library", "Rust csv", [RUST / "csv", "std", csv]),
         ("csv, library", "Sigma std", [OUT / "csv-sigma", "std", csv]),
         ("sort, same quicksort", "C gcc", [OUT / "sort-gcc", "own", sort]),
         ("sort, same quicksort", "C clang", [OUT / "sort-clang", "own", sort]),
         ("sort, same quicksort", "Rust", [RUST / "sort", "own", sort]),
         ("sort, same quicksort", "Sigma", [OUT / "sort-sigma", "own", sort]),
         ("sort, library", "C qsort", [OUT / "sort-gcc", "std", sort]),
         ("sort, library", "Rust sort_unstable", [RUST / "sort", "std", sort]),
         ("sort, library", "Sigma std", [OUT / "sort-sigma", "std", sort])]
    for f in ("records", "source", "binary"):
        size = (OUT / f"{f}.bin").stat().st_size
        for kind, ext, c, rust in (("gz", "gz", "C zlib", "Rust flate2"), ("gz4k", "gz", "C zlib", "Rust flate2"),
                                   ("zst", "zst", "C libzstd", "Rust ruzstd"),
                                   ("zst4k", "zst", "C libzstd", "Rust ruzstd")):
            task = f"{'gzip' if ext == 'gz' else 'zstd'} {f}, {'4 KB' if '4k' in kind else 'whole'}"
            args = [kind, OUT / f"{f}.bin.{ext}", size]
            r += [(task, c, [OUT / "unpack-gcc"] + args), (task, rust, [RUST / "unpack"] + args)]
            if kind != "zst4k":
                r.append((task, "Sigma std", [OUT / "unpack-sigma"] + args))
    return r


def table(rows):
    """rows of (task, who, [ns], extra)"""
    print(f"{'':24}{'':20}{'median ms':>10}{'min':>9}{'max':>9}{'ratio':>8}  ")
    base, last = None, None
    for task, who, ns, extra in rows:
        m = statistics.median(ns)
        if task != last:
            base = m
        print(f"{task if task != last else '':24}{who:20}{m / 1e6:10.1f}{min(ns) / 1e6:9.1f}{max(ns) / 1e6:9.1f}"
              f"{m / base:7.2f}x  {extra}")
        last = task


def speed(rounds, core):
    prepare()
    todo = cases()
    times, answers, peak = {}, {}, {}
    for n in range(rounds):
        for task, who, argv in todo if n % 2 == 0 else todo[::-1]:
            # time's own peak is small; a child of ours would start with Python's
            p = subprocess.run(["/usr/bin/time", "-f", "%M", "taskset", "-c", str(core)] + [str(a) for a in argv],
                               capture_output=True, text=True)
            if p.returncode:
                sys.exit(f"failed: {argv}\n{p.stderr}")
            ns, answer = p.stdout.split(maxsplit=1)
            times.setdefault((task, who), []).append(int(ns))
            peak[task, who] = int(p.stderr.split()[-1]) // 1024
            if answers.setdefault(task.replace("library", "same parser" if "csv" in task else "same quicksort"),
                                  answer) != answer:
                sys.exit(f"{task}: {who} got another answer")
    table([(t, w, times[t, w], f"{peak[t, w]} MB peak") for t, w, _ in todo])


def build(rounds):
    top = OUT / "project"
    shutil.rmtree(top, ignore_errors=True)
    sh(sys.executable, HERE / "project.py", top, 40, 12)
    rs, c, sig = top / "rust", top / "c", top / "sigma"
    jobs = f"-j{os.cpu_count()}"
    cargo = ["cargo", "build", "-q", "--offline", "--manifest-path", rs / "Cargo.toml"]
    kinds = [("optimized", "C gcc -O2", c, "o2", ["make", "-s", "-C", c, jobs, "OUT=o2"], "o2/app"),
             ("optimized", "C clang -O2", c, "c2", ["make", "-s", "-C", c, jobs, "OUT=c2", "CC=clang"], "c2/app"),
             ("optimized", "Rust --release", rs, "target", cargo + ["--release"], "target/release/app"),
             ("optimized", "Sigma -O2", sig, ".sigma-cache", [SIGC, "main.sig", "-O2", "-o", "app"], "app"),
             ("debug", "C gcc -O0", c, "o0", ["make", "-s", "-C", c, jobs, "OUT=o0", "OPT=-O0"], "o0/app"),
             ("debug", "C clang -O0", c, "c0", ["make", "-s", "-C", c, jobs, "OUT=c0", "OPT=-O0", "CC=clang"], "c0/app"),
             ("debug", "Rust debug", rs, "target", cargo, "target/debug/app"),
             ("debug", "Sigma -O0", sig, ".sigma-cache", [SIGC, "main.sig", "-O0", "-o", "app"], "app")]
    # std built once beforehand, as Rust's std and libc are
    for k in kinds:
        if k[1].startswith("Sigma"):
            sh(*k[4], cwd=sig)
    clean, edit, nothing, answers = {}, {}, {}, {}

    def timed(into, key, k, tag):
        t = time.perf_counter_ns()
        sh(*k[4], cwd=k[2])
        into.setdefault(key, []).append(time.perf_counter_ns() - t)
        got = sh(k[2] / k[5])
        if answers.setdefault(tag, got) != got:
            sys.exit(f"{k[1]}: another answer after {tag}")

    source = {c: c / "m20.c", rs: rs / "src/m20.rs", sig: sig / "m20.sig"}
    for n in range(rounds):
        for k in kinds:
            key = k[0], k[1]
            shutil.rmtree(k[2] / k[3], ignore_errors=True)
            if k[2] == sig:  # std's modules are in the toolchain's own cache
                for f in sig.glob("*app*"):
                    f.unlink()
                for f in sig.glob(".app*"):
                    f.unlink()
            timed(clean, key, k, "clean")
            timed(nothing, key, k, "clean")
            f = source[k[2]]
            old = f.read_text()
            # the constant in the fifth function of module 20
            at = [m.start(1) for m in re.finditer(r"/ 3 \+ (\d+)", old)][4]
            f.write_text(old[:at] + "7" + old[at:])
            timed(edit, key, k, "edit")
            f.write_text(old)
    if answers["clean"] == answers["edit"]:
        sys.exit("the edit changed nothing")
    for name, d in (("clean build", clean), ("after the edit", edit), ("nothing to do", nothing)):
        print(f"\n{name}")
        table([(m, w, d[m, w], "") for m, w, *_ in kinds])


def main():
    a = argparse.ArgumentParser()
    a.add_argument("what", nargs="*", default=["speed", "build"])
    a.add_argument("--rounds", type=int)
    a.add_argument("--core", type=int, default=7)
    a = a.parse_args()
    if "speed" in a.what:
        speed(a.rounds or 5, a.core)
    if "build" in a.what:
        build(a.rounds or 3)


main()
