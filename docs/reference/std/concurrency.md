# Concurrency

Concurrency is provided by the library; the language has no keywords for it. There are two
mechanisms:

| Mechanism | Module | Application |
|---|---|---|
| threads | `std::thread` | a small number of concurrent computations |
| tasks | `std::io` | a large number of concurrent operations, such as connections |

Data that is shared between them is accessed through the handles of `std::sync::shared`.

## Threads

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

- `thread::spawn` takes an [`isolated`](../concepts/isolated.md) closure. It may capture sendable
  values by `value` and owned handles by `move`. A borrow of a local and an access to a mutable
  global are rejected (S021).
- `thread::join` waits for the end of the thread. Every thread must be joined.
- `try_spawn` in `std::sync::thread` returns an error if the system cannot create a thread.
- A thread cannot be terminated by another thread. A request to end is communicated through shared
  data.

## Shared data

A handle holds one reference to synchronized data. The data is freed when the last handle is
dropped. `clone[]` creates a further handle, which is transferred to a thread with `move`.

| Constructor | Contents | Operations |
|---|---|---|
| `shared::counter_new[n]?` | an `i64` | `add`, `get`, `set_to`, `compare_exchange` |
| `shared::shared_new[T][v]?` | a value protected by a lock | `get`, `set_to`, `update[f]` with an `isolated func` |
| `shared::chan_new[T][n]?` | a queue of up to `n` values | `send`, `recv`, `close` |

```sigma run title="A thread that receives from a channel"
use[std::io];
use[std::thread];
use[std::sync::shared];

func main[] return[i64!_] {
    mut jobs = shared::chan_new[i64][8]?;
    mut total = shared::counter_new[0]?;
    expr todo = jobs.clone[];
    expr sum = total.clone[];
    expr worker = thread::spawn[closure[move[todo], move[sum]][] {
        mut open = true;
        limit[open] {
            match todo.recv[] {
                Ok[n] => { sum.add[n * n]; },
                Err[_] => { set open = false; },
            };
        };
        todo.drop[];
        sum.drop[];
    }];
    over[n = 1 to 10] { jobs.send[n]; };
    jobs.close[];
    thread::join[worker];
    io::print[total.get[], "\n"];
    jobs.drop[];
    total.drop[];
    return Ok[0];
}
```

```text expect=0
385
```

`send` waits while the channel is full and returns `false` if it is closed. `recv` waits while the
channel is empty and returns an error if it is closed and empty.

The modules `std::sync::mutex`, `rwlock`, `semaphore`, and `atomic` contain the underlying
primitives. Sharing a primitive between threads requires its address and therefore `@unsafe`. The
handles are preferred.

## Tasks

A task is a function with its own stack that is scheduled in user space. When a task waits for
input or a timer, its thread executes another task.

Tasks are executed by a runtime, which is passed as a value to the code that requires it:

| Runtime | Execution |
|---|---|
| `io::tasks_new[]` | on the current thread, one task at a time |
| `io::pool_new[n]` | on `n` threads |
| `io::threaded_new[]` | on a separate thread for each task |

`io::async` starts a closure and returns a future. `io::await` waits for its result:

```sigma run title="Tasks on several threads"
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

| Function | Semantics |
|---|---|
| `io::async[T][rt, f]` | starts `f`; executes it immediately if the runtime has no capacity |
| `io::concurrent[T][rt, f]` | starts `f`, or returns `Unavailable` |
| `io::async_local[T][rt, f]` | for `tasks` only; `f` may borrow from the calling function |
| `io::await[T][rt, future]` | waits for the result |
| `io::await_for[T][rt, future, ns]` | waits with a time limit; after `Timeout`, the future must still be awaited or cancelled |
| `io::cancel[T][rt, future]` | requests cancellation and waits |

Every future must be awaited or cancelled exactly once, which releases it.

The tasks of an `io::tasks_new[]` runtime do not execute simultaneously and may therefore access
data of the function that started them:

```sigma run title="Tasks on one thread"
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

### Waiting operations

A task must wait through operations that take the runtime, such as `rt.sleep[ns]`,
`stream.read_on[rt, buf]`, and `listener.accept_on[rt]`. An operation without a runtime, such as
`time::sleep`, blocks the thread and all of its tasks.

An `isolated` closure cannot capture a runtime. It captures a handle, `io::handle_of[rt]`, from which
`h.runtime[]` obtains the runtime.

## Groups

A group starts several tasks and waits for or cancels all of them:

```sigma run title="A group of tasks"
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

- The results of the tasks are discarded. A task reports a result through a channel.
- Cancellation is a request. A waiting operation returns early; a computation must test
  `rt.cancel_requested[]`.
- After `wait` or `cancel`, the group is empty and may be reused. `deinit[]` releases it.

`std::io::cancel` provides tokens that cancel work across groups. `std::io::sync` provides a lock, a
semaphore, and a channel that suspend a task without blocking its thread.

> **Lowering.** A thread is created with `clone` and has its own stack. A task switch exchanges
> stacks in user space. Locks use futexes on Linux.
