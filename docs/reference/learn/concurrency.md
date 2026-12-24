# Concurrency

A thread executes a function concurrently with the rest of the program. The compiler
rejects closures that would give two threads unsynchronized access to the same variable.

## Threads

```sigma run title="Starting and joining a thread"
use[std::io];
use[std::thread];

func main[] {
    expr start = 40;
    expr t = thread::spawn[closure[value[start]][] {
        io::print["worker ", start + 2, "\n"];
    }];
    thread::join[t];
    io::print["done\n"];
}
```

```text expect=0
worker 42
done
```

`thread::spawn` takes a closure. The thread receives a copy of `start`. A `borrow` capture
is rejected. `thread::join` waits for the thread to end.

## Shared data

The module `std::sync::shared` provides handles to synchronized data. Each thread holds
its own handle:

```sigma run title="A shared counter"
use[std::io];
use[std::thread];
use[std::sync::shared];

func main[] return[i64!_] {
    mut total = shared::counter_new[0]?;
    expr mine = total.clone[];
    expr t = thread::spawn[closure[move[mine]][] {
        over[i = 0 until 1000] { mine.add[1]; };
        mine.drop[];
    }];
    over[i = 0 until 1000] { total.add[1]; };
    thread::join[t];
    io::print[total.get[], "\n"];
    total.drop[];
    return Ok[0];
}
```

```text expect=0
2000
```

`clone` creates a further handle, `move` transfers it to the thread, and `drop` releases
it. The data is freed with the last handle.

## Channels

A channel transfers values from one thread to another:

```sigma run title="A channel between two threads"
use[std::io];
use[std::thread];
use[std::sync::shared];

func main[] return[i64!_] {
    mut results = shared::chan_new[i64][4]?;
    expr out = results.clone[];
    expr t = thread::spawn[closure[move[out]][] {
        over[n = 1 to 5] { out.send[n * n]; };
        out.close[];
        out.drop[];
    }];

    mut sum = 0;
    mut open = true;
    limit[open] {
        match results.recv[] {
            Ok[v] => { set sum += v; },
            Err[_] => { set open = false; },
        };
    };
    thread::join[t];
    results.drop[];
    io::print[sum, "\n"];
    return Ok[0];
}
```

```text expect=0
55
```

The channel holds up to four values. `send` waits while it is full, and `recv` waits while
it is empty. After `close`, `recv` returns the remaining values and then an error, which
ends the loop.

## Tasks

A runtime such as `io::pool_new[n]` executes many tasks on a fixed number of threads and
returns the result of each task. See [Concurrency](../std/concurrency.md).

## Exercises

1. Compute the sum of the integers 1 to 1 000 000 with two threads.
2. Send words through a channel of `str` and count them in the receiving thread.

In depth: [`isolated`](../concepts/isolated.md).
Next: [A complete program](project.md)
