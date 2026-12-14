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

## Runtime values

`std::io` models concurrency as part of I/O. A runtime is an interface
value; code that wants concurrency takes it as a parameter and calls through
it. The same code therefore runs on threads, on stackful tasks, or inline.

| Name | Module | Meaning |
|---|---|---|
| `threaded` | `std::io::threaded` | one native thread per future |
| `tasks` | `std::io::tasks` | stackful tasks on one thread, cooperatively scheduled |
| `pool` | `std::io::pool` | stackful tasks on several threads |
| `runtime` | `std::io::concurrency` | the interface a runtime implements |
| `future[T]` | `std::io::concurrency` | a launched computation's result |
| `async[T]` | `std::io::concurrency` | run a closure; if the runtime has no free unit, run it inline now |
| `concurrent[T]` | `std::io::concurrency` | run a closure, or fail with `Unavailable` |
| `await[T]` | `std::io::concurrency` | wait for a future's result |
| `cancel[T]` | `std::io::concurrency` | request cancellation, then wait for the result |
| `group` | `std::io::group` | a set of units awaited or cancelled together |

- `async` may run the closure inline, on the calling stack, when no unit is
  free. The closure must not wait for work that only a concurrent caller
  would do.
- Every future is awaited or cancelled exactly once. That is what gives its
  frame, stack, and closure environments back.
- `await_for[rt, fu, ns]` returns `Err[Timeout]` and leaves the future
  pending. Await or cancel it later, still exactly once.
- A group drops the results of its units. A unit reports through shared state
  or a channel. `wait` and `cancel` leave the group empty and ready for more
  units; `deinit` frees its list.
- Cancellation is cooperative. A unit sees a request through
  `cancel_requested` and returns early; the runtime does not stop it.
- A `handle` is the two-word, sendable form of a runtime. An isolated closure
  captures a `handle`, because it holds no pointer type.

A group launches three units on a task runtime, waits for them, then
cancels two sleeping units:

```sigma run title="A group awaited and cancelled"
use[std::io];

func nap[h: io::handle] return[i64] {
    expr rt = h.runtime[];
    rt.sleep[5000000000];
    if[rt.cancel_requested[]] {
        io::print["stopped\n"];
    } else {
        io::print["slept\n"];
    };
    return 0;
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    mut g = io::group_new[];
    over[i = 0 until 3] {
        io::group_async[i64][addr[g], rt, closure[value[i]][] return[i64] {
            io::print["unit ", i, "\n"];
            return i;
        }];
    };
    addr[g].wait[rt];
    io::print["pending ", addr[g].pending[], "\n"];
    over[j = 0 until 2] {
        io::group_async[i64][addr[g], rt, closure[value[h]][] return[i64] { return nap[h]; }];
    };
    rt.sleep[1000000];
    addr[g].cancel[rt];
    io::print["pending ", addr[g].pending[], "\n"];
    addr[g].deinit[];
    tk.deinit[];
}
```

```text expect=0
unit 0
unit 1
unit 2
pending 0
stopped
stopped
pending 0
```

## Stackful tasks

A stackful task is a coroutine with its own stack, switched in user space. A
task suspends at an I/O operation and lets another task run; its OS thread
continues. A thread blocks instead. Choose the runtime by what the work does.

- `io::tasks` runs every task on the thread that awaits it. Tasks of one
  runtime never run at once, so a task may touch the caller's state.
- `io::pool` runs stackful tasks on several threads. The same rules as a
  thread apply to state shared across them.
- `async_local` takes a plain closure, not an isolated one, on a `tasks`
  runtime. It is only for runtimes that keep every unit on the calling
  thread.
- A task keeps its own copy of the runtime's error state, so a task that
  suspends between raising an error and reporting it keeps its rows.
- Stackful tasks exist on the current targets: amd64, arm64, rv64, and arm32.
  A target without them reports `has_threads[]` false.

On `io::tasks`, `async_local` takes a plain closure and every task runs on
the thread that awaits it:

```sigma run title="Stackful tasks on one thread"
use[std::io];

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    mut futs: array[io::future[i64], 3];
    over[i = 0 until 3] {
        set futs[i] = io::async_local[i64][addr[tk], closure[value[i]][] return[i64] {
            io::print["task ", i, "\n"];
            return i;
        }];
    };
    mut total: i64 = 0;
    over[i = 0 until 3] { set total += io::await[i64][rt, futs[i]]; };
    io::print["total ", total, "\n"];
    tk.deinit[];
}
```

```text expect=0
task 0
task 1
task 2
total 3
```

On `io::pool`, `async` takes an isolated closure. Four workers run eight
tasks, and each result comes back through `await`:

```sigma run title="Stackful tasks on several threads"
use[std::io];

func main[] {
    mut pl = io::pool_new[4];
    expr rt: io::runtime = addr[pl];
    mut futs: array[io::future[i64], 8];
    over[i = 0 until 8] {
        set futs[i] = io::async[i64][rt, closure[value[i]][] return[i64] { return i * i; }];
    };
    mut sum: i64 = 0;
    over[i = 0 until 8] { set sum += io::await[i64][rt, futs[i]]; };
    io::print["sum ", sum, "\n"];
    pl.deinit[];
}
```

```text expect=0
sum 140
```

## Isolated threads

A unit of work is a closure. `thread::spawn` requires an `isolated` closure
that captures only sendable values (S021). An `isolated` closure owns its
captures and does not share mutable state with the parent.

- A shared value is behind a mutex or an atomic. The type system does not
  insert locks. The capture rule prevents data races at compile time, with no
  runtime check.
- An isolated function may read memory reachable from its parameters and
  captures, and immutable globals. It may not touch mutable globals.
- Atomics use explicit orderings: `relaxed`, `acquire`, `release`, `acq_rel`,
  and `seq_cst`. The default is the one the API names, not an implicit global
  order.
- There is no way to stop another thread. Cancellation is cooperative, above
  the platform.
- An `Err` that leaves a thread entry is reported by `std::zork::fail` and
  ends the program with status 1.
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
