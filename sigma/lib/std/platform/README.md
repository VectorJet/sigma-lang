# platform

The OS and machine boundary of libsig; everything above (`io`, `sync`, `fs`,
...) reaches the kernel through here. Modelled on musl's split between
architecture-independent code and `arch/<arch>/`.

| Module | What |
|---|---|
| `syscall/syscall` | system calls by number at run time (`syscall0..6`), one `@asm` body per target (rax/x8/a7 convention, as musl's `syscall_arch.h`) |
| `syscall/calls` | every call that exists on all three targets (325) as `sys_<name>[...]`; generated; the backend resolves the number |
| `syscall/posix` | the classic calls (`open`, `stat`, `pipe`, `dup2`, `fork`, `poll` ...) on every target, built on `calls` the way musl does |
| `syscall/errno` | all `E*` values, `is_error`, `errno_of`, `name`, `message` (musl's texts) |
| `linux/<arch>/syscalls` | the full syscall number table for that architecture (generated from musl) |
| `linux/consts` | the 4695 constants identical on all three targets (O_*, AT_*, SIG*, MAP_*, socket, epoll ...), generated |
| `linux/<arch>/abi` | what is specific to one target: differing flag values, hwcaps, register indices, byte offsets of `struct stat` / `k_sigaction` / `ucontext` / `jmp_buf`, generated |
| `linux/select` | `select::O_DIRECTORY[]`, `select::KSTAT_ST_MODE[]` ... the current target's value, one `@asm` body per target (the language has no conditional constants) |
| `linux/arch` | machine primitives, one `@asm` per target: thread pointer, `context_save`/`context_restore` (setjmp/longjmp), the `rt_sigreturn` stub, `flush_icache`, `cpu_relax` |
| `linux/kstat` | `struct stat` through the per-arch offsets: `st_mode`, `st_size`, `is_dir` ... |
| `linux/auxv` | the auxiliary vector (page size, hwcap, AT_RANDOM, vDSO) read from /proc/self/auxv |
| `atomic/ops` | native atomics with explicit orderings (`fetch_add64_acquire`, `cas32_seqcst`, `load64_acquire`, `store32_release`, fences), 189 generated `@asm` functions: lock-prefixed on amd64, ldaxr/stlxr loops on arm64, amo*/lr-sc on rv64 |
| `virtual_memory/mapping` | mmap, mprotect, mremap, madvise, mlock, msync, mincore, brk/sbrk, memfd, huge pages, `MAP_32BIT`; page-size helpers |
| `virtual_memory/region` | reserve / commit / decommit, guard pages, executable regions (`make_executable` flushes the instruction cache) |
| `concurrency/interface` | the portable concurrency contract: `freestanding`/`has_threads`, `stack_alloc`/`stack_release`, `thread_start`/`thread_wait_exit`, `yield_now`, `park`/`unpark`. The only way above platform to threads and parking |
| `linux/thread` | the Linux backend of `thread_start`/`thread_wait_exit` (exit word via CLONE_CHILD_CLEARTID) |
| `linux/futex` | futex wait/wake and `sched_yield`: the Linux backend of `park`/`unpark`/`yield_now` |
| `linux/clone` | the per-target thread-start shim (`clone_start`) |
| `ffi/c_abi`, `ffi/libdl` | calling C through function pointers; dlopen / dlsym |
| `linux/signal` | `rt_sigaction` (restorer where the target needs one), `SA_SIGINFO` handlers with ucontext access, masks, pending, alternate stacks, `raise`/`kill` |

Generators: `tools/platform/gen_syscalls.sigs` (tables; also feeds sigil's
`syscall <name>` resolver), `tools/platform/gen_platform.sigs` (errno, calls) and
`tools/platform/gen_arch.sigs` (constants, per-arch deltas, `select`) and
`tools/platform/gen_atomic.sigs` (`atomic/ops`).
They read `build/external/musl` and their output is committed.
