# async

Superseded: there is no separate `std::async`. Concurrency is part of
`std::io` (after Zig 0.16's `Io`): `io::runtime` is an interface value, and
`io::async` / `io::concurrent` / `io::await` / `io::cancel` run code through
whichever runtime the caller passes.

| Module | What |
|---|---|
| `io/concurrency` | the `runtime` interface, `future[T]`, the generic wrappers, frames |
| `io/threaded` | one native thread per launched unit |
| `io/tasks` | stackful tasks on one thread, FIFO or seeded order (deterministic); epoll + timers |
| `io/pool` | stackful tasks on N worker threads (tasks migrate between workers) |
| `io/endpoint` | a descriptor through a runtime as a reader / writer |
| `platform/concurrency/context` | per-arch stack switch (`ctx_swap`, `ctx_start`, `ctx_call`) |

I/O through a runtime (`rt.read` / `rt.write` / `rt.sleep`, or the slice
forms `io::read_on` / `io::write_on` / `io::sleep_on`) is colourless: on the
task runtime the calling task is suspended until its descriptor is ready or
its deadline passes, and the scheduler waits on all of them in one ppoll(2);
on the threaded runtime they are plain blocking calls.

`io::async_local[T][tk, f]` runs a plain (non-isolated) closure as a task of
an `io::tasks` runtime, so task code can print and use readers/writers.

Open: a pool task's outside await costs a futex wake round trip; work
stealing / per-worker queues only if benchmarks ask for them.
