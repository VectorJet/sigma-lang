# Concurrency

Concurrency is provided by the standard library and has no dedicated
keywords. `std::io` provides
runtimes with native threads or stackful tasks, and `std::sync` provides
mutexes, channels, and atomics.

## Table

| Name | Module | Model |
|---|---|---|
| `thread::spawn` | `std::sync::thread` | one native thread per unit |
| `io::threaded` | `std::io::threaded` | one native thread per unit |
| `io::tasks` | `std::io::tasks` | stackful tasks on one thread |
| `io::pool` | `std::io::pool` | stackful tasks on several threads |
| `mutex`, `rwlock` | `std::sync` | blocking mutual exclusion |
| `channel` | `std::sync::channel` | typed message passing |
| `atomic` | `std::sync::atomic` | load, store, compare-exchange |

## Rules

- A unit of work is a closure. `thread::spawn` requires an `isolated`
  closure that captures only sendable values (S021).
- `isolated` means the closure owns its captures and does not share mutable
  state with the parent.
- A shared value is either behind a mutex or an atomic; the type system does
  not insert locks. Data races are prevented at compile time by the capture
  rule, with no runtime check.
- `io::*` runtimes are values. `await`, `cancel`, and `group` operate on the
  units of one runtime value.
- A task may suspend at an I/O operation; a thread does not. Choose the
  runtime by what the work does.
- Atomics use explicit orderings (`relaxed`, `acquire`, `release`,
  `acq_rel`, `seq_cst`). The default is the one the API names, not an
  implicit global.
- There is no `std::async`. Concurrency is in `std::io` because it is an I/O
  model: a task waits for a descriptor without blocking a thread.
- A program with no concurrency links none of these runtimes. They are
  separate modules, not part of the runtime's start path.

## Example

A thread runs an isolated closure and `join` waits for it:

```sigma run title="Spawning and joining a thread"
use[std::io];
use[std::thread];

func main[] {
    expr start: i64 = 40;
    expr t = thread::spawn[closure[value[start]][] {
        io::print["worker ", start + 2, "\n"];
    }];
    thread::join[t];
}
```

```text expect=0
worker 42
```

> **Lowering.** A native thread is a clone syscall with its own stack. A task
> is a stackful coroutine switched in user space. A mutex is a futex on
> Linux; an atomic is a target instruction with the stated ordering. None of
> this exists unless the program names it.
