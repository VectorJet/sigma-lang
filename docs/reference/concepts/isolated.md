# `isolated`: freedom from shared mutable state

An `isolated` function does not access state that another thread may change. The
property is verified at compile time and is required of code that runs in a
separate thread.

## Rules

An isolated function may use its parameters, its local bindings, and constants.
The following are S054:

- reading or writing a mutable global;
- calling a function that is not isolated.

```sigma run title="An isolated function"
use[std::io];

const RATE: i64 = 19;

isolated func with_tax[cents: i64] return[i64] {
    return cents + cents * RATE / 100;
}

func main[] {
    io::print[with_tax[1000], "\n"];
}
```

```text expect=0
1190
```

The second rule extends the property to all functions that are called directly or
indirectly:

```text
mut hits: i64 = 0;
func note[] { set hits += 1; }
isolated func work[] { note[]; }

error[S054]: A isolated function cannot do this: it calls 'note', which is not of a
             compatible level
```

## Threads

The parameter of `thread::spawn` is an isolated closure. A closure expression in
that position is verified without an annotation:

```sigma run title="A thread with a captured value"
use[std::io];
use[std::thread];

func main[] {
    expr n = 20;
    expr t = thread::spawn[closure[value[n]][] {
        mut sum = 0;
        over[i = 1 to n] { set sum += i; };
        io::print["sum ", sum, "\n"];
    }];
    thread::join[t];
}
```

```text expect=0
sum 210
```

The thread receives a copy of `n`. A `borrow` capture is rejected:

```text
thread::spawn[closure[borrow[n]][] { … }]

error[S021]: A spawned closure cannot borrow[...]: data crosses threads only by
             transfer
```

## Transfer of data

| Mechanism | Used for |
|---|---|
| `value[x]` | values that can be copied |
| `move[x]` | owned handles |
| a channel | a sequence of values |

The handles of [`std::sync::shared`](../std/concurrency.md#shared-data) refer to
synchronized data. Each thread holds its own handle:

```sigma run title="Shared data between threads"
use[std::io];
use[std::thread];
use[std::sync::shared];

func main[] return[i64!_] {
    mut found = shared::counter_new[0]?;
    expr h1 = found.clone[];
    expr h2 = found.clone[];

    expr t1 = thread::spawn[closure[move[h1]][] {
        over[n = 1 to 50] { if[n % 7 == 0] { h1.add[1]; }; };
        h1.drop[];
    }];
    expr t2 = thread::spawn[closure[move[h2]][] {
        over[n = 51 to 100] { if[n % 7 == 0] { h2.add[1]; }; };
        h2.drop[];
    }];

    thread::join[t1];
    thread::join[t2];
    io::print[found.get[], "\n"];
    found.drop[];
    return Ok[0];
}
```

```text expect=0
14
```

The order in which the threads execute is not specified. The result does not
depend on it.

## `isolated` and `pure`

| Property | `pure` | `isolated` |
|---|---|---|
| input and output | not permitted | permitted |
| assignment to local bindings | permitted | permitted |
| access to mutable globals | not permitted | not permitted |

A library function that satisfies the rules should be declared `isolated`, since
an isolated caller cannot call it otherwise.

## Correcting violations

| Diagnostic | Correction |
|---|---|
| the function accesses a mutable global | pass the value as a parameter and return the new value |
| the function calls `f`, which is not isolated | declare `f` isolated if it satisfies the rules |
| a spawned closure cannot borrow | capture by `value`, use a shared handle, or send the result through a channel |

> **Lowering.** `isolated` is verified and erased.

Reference: [Concurrency](../std/concurrency.md),
[Closures](closure.md), [Effects](effects.md).
