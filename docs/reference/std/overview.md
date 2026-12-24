# The standard library

The standard library `std` is distributed with the compiler. It is a hierarchy of
modules. A program contains only the modules it imports.

## Modules by purpose

| Purpose | Module | Page |
|---|---|---|
| output, line input, buffering | `std::io` | [Input and output](io.md) |
| width, precision, and base | `std::fmt::format` | [Formatting](fmt.md) |
| searching, trimming, and parsing text | `std::core::strings` | [Text](strings.md) |
| construction of text | `std::collections::text` | [Text](strings.md) |
| regular expressions, text comparison | `std::text::regex`, `std::text::diff` | [Regular expressions and diffs](regex-diff.md) |
| lists, maps, and sets | `std::collections::…` | [Collections](collections.md) |
| optionals and results | `std::core::option`, `std::core::result` | [Core utilities](core.md) |
| floating-point functions | `std::core::math` | [Core utilities](core.md) |
| memory | `std::alloc::heap` | [Allocation](alloc.md) |
| files and directories | `std::fs::file` | [File system](fs.md) |
| processes, arguments, environment | `std::process::cmd`, `std::process::args` | [Processes](process.md) |
| clocks, dates, and timestamps | `std::time` | [Time](time.md) |
| random numbers, big integers, identifiers | `std::num::prng`, `std::num::bigint`, `std::uuid` | [Numbers and identifiers](num.md) |
| JSON, TOML, YAML, XML, INI, CSV | `std::encoding::…` | [Data formats](encoding.md) |
| compression and checksums | `std::comp::…` | [Compression](comp.md) |
| hashing, signatures, encryption | `std::crypto::…` | [Cryptography](crypto.md) |
| sockets, addresses, URLs, TLS | `std::net` | [Networking](net.md) |
| HTTP client and server | `std::http` | [HTTP](http.md) |
| threads, synchronization, tasks | `std::thread`, `std::sync::shared`, `std::io` | [Concurrency](concurrency.md) |
| persistent key-value storage | `std::db::kv` | [Key-value store](kv.md) |
| scripts | `std::script` | [Scripts](script.md) |
| tests and build programs | `std::test`, `std::build::plan` | [Testing and building](test-build.md) |
| terminal output and user interfaces | `term::…` | [Terminal](term.md) |

## Imports

```sigma run title="Import forms"
use[std::io];
use[std::core::strings];
use[max from std::core::order];

func main[] {
    io::print[strings::trim["  hi  "], " ", max[3, 7], "\n"];
}
```

```text expect=0
hi 7
```

The last component of the path becomes the qualifier: `use[std::core::strings]` binds
`strings`. Two modules with the same last component require an alias, as in
`use[std::io::error as io_error]`. See [Modules](../basics/modules.md).

## Conventions

The following conventions apply to every module.

- **Errors.** A function that can fail returns `T!E`. `io::print` is an exception and has
  no result.
- **Allocation.** A function that allocates takes an allocator or returns an `own` value.
  An `own str` is released with `text::free`, and a container with its `deinit[]`.
- **Views.** A result of type `str` without `own` refers to an argument and is valid as
  long as the argument.
- **Output buffers.** A function that writes to memory takes a `mut slice[u8]` and returns
  the number of bytes written. `buf[0 until n] as str` views the result as text.
- **Construction and release.** Constructors are named `new` or end in `_new`. The
  corresponding release is `deinit`, `close`, or `drop`.
- **Bytes and text.** `"abc" as slice[u8]` and `bytes as str` convert without a copy.

## Module listings

The pages of this part describe each area and its principal functions. A module name
links to a generated listing of all its declarations. The listings are also available
from the command line:

```text
sig doc serve                      # this site, on your machine
sig doc --public sigma/lib/std -o out     # Markdown for every module
```

The modules under `std::platform` contain the interface to the operating system. They are
internal and may change without notice.
