<p align="center"><img src="docs/assets/chomper.svg" width="256" alt=""></p>

# Sigma

**A systems language with no libc and no LLVM: its own backend, its own linker,
and its own C frontend, all in one self-hosted toolchain.**

[Try it in your browser](https://vectorjet.github.io/sigma-lang/playground.html) ·
[Download 0.1.0](https://github.com/VectorJet/sigma-lang/releases) ·
[Language reference](https://vectorjet.github.io/sigma-lang/)

~~~sigma
use[std::io];

// `num` is a meta-type: each call site gets its own concrete instance.
func twice[x: num] return[num] {
    return x + x;
}

// Integer widths have no ceiling. 3^200000 has 316,993 bits
// and folds exactly at compile time.
type Astronomical = u[2 ^ 1000];
const BIG: Astronomical = 3 ^ 200000;
const BIG_MOD: i64 = (BIG % 1000000007) as i64;

func main[] {
    io::print["twice[3]    = ", twice[3], "\n"];     // i64
    io::print["twice[1.25] = ", twice[1.25], "\n"];  // f64
    io::print["3^200000 mod 1e9+7 = ", BIG_MOD, "\n"];
}
~~~

<sub>Lines taken from [meta_types.sig](examples/language/meta_types.sig) and
[huge_widths.sig](examples/language/huge_widths.sig).</sub>

Sigma compiles to native code for x86-64, AArch64 and RISC-V 64 (and the Game Boy
Advance) through sigIL, a typed SSA IR grown out of QBE. There is no libc
underneath: libsig talks to the kernel with raw syscalls.

The language specification is the [Sigma book](docs/book/sigma-book.md). The
book describes both implemented behavior and features explicitly marked as
future or planned; those markings matter. The compiler and standard-library
implementation status is summarized below and in the architecture documents.

## Why Sigma

- **No libc, no LLVM.** The sigIL backend, the sigld linker and the sigcc C frontend are in-tree.
- **Self-hosted**, bootstrapped from a hand-written NASM compiler.
- **Compile-time Sigma.** Meta-types like `num` act as implicit generics; syntax forms and listeners run at compile time.
- **Integers of any width.** `u[2 ^ 1000]` is an ordinary type that folds at compile time.
- **C interop** by importing C headers.
- **One file.** `sig` is the compiler, linker, formatter and docs server.

## How Sigma was built

I designed the language, wrote the original NASM compiler and most of the examples
by hand. Most of today's compiler code was written by Claude under my direction.

## Quick start

Download the archive for your machine from
[Releases](https://github.com/VectorJet/sigma-lang/releases) (Linux amd64,
arm64 or rv64). It needs no other tools: **sig** is the whole toolchain in
one file.

~~~sh
tar xzf sigma-VERSION-linux-amd64.tar.gz
export PATH="$PWD/sigma-VERSION-linux-amd64/bin:$PATH"
~~~

Save this as **hello.sig**:

~~~sigma
use[std::io];

func main[] {
    io::println[["hello, sigma"]];
}
~~~

Compile and run it:

~~~sh
sig hello.sig -o hello
./hello
~~~

Expected output:

~~~text
hello, sigma
~~~

Read the language reference locally, with a playground that compiles in your
browser:

~~~sh
sig doc serve              # http://127.0.0.1:8000/
~~~

Or read it online at <https://vectorjet.github.io/sigma-lang/>.

Each archive holds:

~~~text
sigma-VERSION-linux-ARCH/
  bin/sig                  the whole toolchain in one file
  lib/libsig/ARCH/         the standard library, prebuilt (libsig.a/.so)
  share/sigma/reference/   the language reference and playground
  LICENSE  THIRD_PARTY_NOTICES.md  licenses/
~~~

## Build from source

You only need this to work on Sigma itself. The supported hosted build and
runtime path is Linux on x86-64. Install the host build tools for your distribution (alpine, arch, fedora, debian, ubuntu,
void or gentoo; x86-64 or AArch64): a C compiler, NASM, the amd64/arm64/rv64
and ARM bare-metal cross toolchains, QEMU user emulation and GDB:

~~~sh
make install-deps debian
~~~

Bootstrap the toolchain, compile the first example, and run it:

~~~sh
make
build/sigc examples/basics/hello.sig -o build/hello
./build/hello
~~~

Expected output:

~~~text
hello, sigma
~~~

**make** is the bootstrap and nothing else: the bootstrap compiler
(bootstrap/legacy), **build/sigcc** (Sigma's C compiler), **build/sigil** (the
sigIL backend), **build/sigc** (the Sigma compiler) and **build/sigld**
(Sigma's linker, which links everything after it). Every other step is a
SigScript under **tools/tasks**, run with **build/sigc run**.

Install the compiler and its companion tools, runtime and standard library:

~~~sh
make install PREFIX="$HOME/.local"
export PATH="$HOME/.local/bin:$PATH"
~~~

The default prefix is **/usr/local** (use **sudo make install** for a
system-wide install). **DESTDIR** is supported for package staging, and
**make uninstall** removes the installed Sigma toolchain.

## Build and test

| Command | Purpose |
|---|---|
| **make install-deps** *distro* | Install the host packages (cross toolchains, QEMU, GDB) |
| **make** | Bootstrap: build/sigcc, build/sigil, build/sigc, build/sigld |
| **make install** / **make uninstall** | Install or remove sigc, sigcc, sigil, sigld, the standard library and runtime |
| **make test** | Run every test (tools/tasks/test.sigs) |
| **make ci** | Run the complete CI gate (tools/tasks/ci.sigs) |

One part alone, with **build/sigc run tools/tasks/**_task_**.sigs**:

| Task | Purpose |
|---|---|
| **fe-core**, **fe-libsig**, **fe-unit**, **fe-term**, **fe-examples**, **fe-tools** | Frontend, standard-library, platform, filesystem, terminal, example and tool suites on amd64, arm64 and rv64 |
| **sigil** | Every sigIL backend gate, including arm32 (one alone: **tools/tasks/sigil/**_gate_**.sigs**) |
| **project** | The project/build-file layer |
| **sigcc** | The C frontend on amd64, arm64 and rv64 |
| **sigld** | The linker's own tests |
| **bootstrap** | The bootstrap compiler |
| **zork**, **interp** | Diagnostics regressions; the interpreter and REPL |
| **fmt**, **nit**, **unsafe-audit** | Format (**--check** to only report), lint, unsafe audit |
| **sigma** | Build libsig and the hosted example matrix (**build/sigc --build**) |
| **book-corpus** | Parse the book's code examples (tools/tasks/book-corpus.sigs) |
| **book-semantic** | Type-check the book's code examples against a baseline (tools/tasks/book-semantic.sigs) |
| **gba-build**, **gba** | Link the Game Boy Advance ROMs; run them in mGBA |

**build/sigc book** renders the book as build/sigma-book.pdf (pandoc + typst, from **make install-deps** *distro* **dev**).

The CI gate also needs the cross toolchains: **make install-deps** installs
them, and [the CI workflow](.github/workflows/ci.yml) is the Ubuntu set. The
GBA emulator tests are separate: **tools/tasks/gba.sigs** runs them when mGBA
tooling is installed.

After cloning, install the repository's optional local Git hooks once:

~~~sh
build/sigc run tools/compiler-tools/install-hooks.sigs
~~~

The pre-commit hook checks staged whitespace and guards against accidental
generated binaries. The pre-push hook runs **make ci**; an exceptional bypass
is documented in the hook itself.

## Current target support

| Target | Status in this repository |
|---|---|
| Linux x86-64 | Primary hosted target; full frontend, standard-library and C-interop suites run in CI |
| Linux AArch64 | Hosted cross-target; frontend, standard-library and C-interop suites run in CI |
| Linux RISC-V 64 | Hosted cross-target; covered by the same CI suites, but still marked in progress in the specification |
| ARMv4T / Game Boy Advance | Separate freestanding ROM and hardware-library path; backend gates and ROM builds are tested, emulator tests are optional |

The backend contains additional ABI-oriented work, but that does not by itself
mean the compiler, runtime, standard library and toolchain are supported on an
operating system. macOS is not in the current end-to-end release test matrix;
FreeBSD and Windows are not supported hosted targets.

## What is implemented

The current tree includes the feature-oriented Sigma frontend, its frozen
minimum-host bootstrap snapshot, sigIL and its multi-architecture backend,
the chibicc-derived **sigcc** C frontend, the libsig standard library, Linux
system interfaces, project/build-file support, and the GBA library and ROM
tooling.

**sigma/sigld** is the repository's linker. Concurrency lives in `std::io`
as runtime values (`io::threaded`, `io::tasks`, `io::pool`), not in a
separate `std::async`; `std::crypto` is implemented, and the test harness is
`std::test`. Features the book marks planned or future are listed in its
Appendix D.

## Repository map

~~~
build.sig                 Sigma's build description
examples/                 Hosted programs and GBA projects
sigma/compiler/           Current frontend, organized by language feature
bootstrap/frozen/    Frozen minimum-host compiler snapshot
sigma/lib/std/            libsig standard library
sigma/sigil/              sigIL backend (QBE-derived; see its LICENSE)
sigma/sigcc/              C frontend (chibicc-derived; see its LICENSE)
sigma/sigld/              Sigma's linker
bootstrap/                Assembly seed and bootstrap compiler
runtime/                  Hosted and GBA runtime support
tests/                    Integration, backend, bootstrap and GBA tests
tools/                    Build, test, documentation and GBA tooling
docs/book/                Language specification
~~~

## Documentation

- [The Sigma language reference](docs/reference/index.md) — the rules, with runnable, tested examples
- [The Sigma book](docs/book/sigma-book.md) — language and implementation specification
- [Compiler architecture](sigma/compiler/ARCHITECTURE.md)
- [Standard-library architecture](sigma/lib/std/ARCHITECTURE.md)
- [Example catalog](examples/README.md)
- [GBA tooling](tools/gba/README.md)
- [Contributing](CONTRIBUTING.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)

## License

Unless a file or component says otherwise, original Sigma source code, the
standard library, runtime, documentation, tests and project tooling are
licensed under the [MIT License](LICENSE), copyright (c) 2026 VectorJet.
Third-party components and generated material retain their respective
licenses and notices; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
In particular, the licenses in **sigma/sigil/** and **sigma/sigcc/** apply to
those components, not as substitutes for this repository's license.
