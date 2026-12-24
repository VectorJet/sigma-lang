# `before`, `after` and `timeline`: program order

The top-level steps of a program form an execution graph. Hooks and a `timeline`
add steps and ordering constraints to this graph. The compiler verifies that the
graph has a valid order and emits the steps in that order.

## Hooks

A hook is a function whose declaration states its position relative to another
function:

```sigma run title="Hooks around main"
use[std::io];

mut ready: bool = false;

func load_settings[] -> before[main] {
    set ready = true;
    io::print["settings loaded\n"];
}

func say_goodbye[] -> after[main] {
    io::print["goodbye\n"];
}

func main[] {
    io::print["running, ready = ", ready, "\n"];
}
```

```text expect=0
settings loaded
running, ready = true
goodbye
```

- A hook has no parameters and no result.
- `@before[main]` on the line before the declaration is equivalent to
  `-> before[main]`.
- An `after[main]` hook executes when `main` returns. It does not execute after
  `halt` or a trap.

## Order between hooks

The target of a hook may be any function, including another hook:

```sigma run title="A hook on a hook"
use[std::io];

func open_database[] -> before[load_users] {
    io::print["1 open database\n"];
}

func load_users[] -> before[main] {
    io::print["2 load users\n"];
}

func main[] {
    io::print["3 serve\n"];
}
```

```text expect=0
1 open database
2 load users
3 serve
```

Constraints that cannot be satisfied together form a cycle. A cycle is C043, and
the diagnostic names the functions in it.

## `timeline`

A `timeline` lists the steps of the program in order:

```sigma run title="A timeline"
use[std::io];

func connect[] { io::print["connect\n"]; }
func report[] { io::print["report\n"]; }
func disconnect[] { io::print["disconnect\n"]; }

func main[] { io::print["main\n"]; }

timeline {
    connect[];
    main[];
    report[];
    disconnect[];
}
```

```text expect=0
connect
main
report
disconnect
```

- A program has at most one timeline (C048). It is declared in the root module.
- An entry that is listed twice executes twice.
- An ordering that is stated by both a hook and the timeline is C044.

## Functional mode

A root module that declares `mode[functional]` has no `main`. Its timeline is the
entry point of the program, and an entry may have constant arguments:

```sigma run title="Functional mode"
mode[functional];
use[std::io];

mut total: i64 = 0;

func add[n: i64] { set total += n; }
func show[] { io::print["total ", total, "\n"]; }

timeline {
    add[10];
    add[32];
    show[];
}
```

```text expect=0
total 42
```

## Selection

| Requirement | Construct |
|---|---|
| a short sequence of steps in one module | calls in `main` |
| initialization that belongs to a module | a `before[main]` hook |
| an explicit order for the whole program | a `timeline` |
| cleanup that belongs to one function | [`defer`](defer.md) |

A hook is not visible in the body of `main`. A step that a reader of `main` must
know about should be a call.

> **Lowering.** The compiler emits the steps as direct calls in the entry sequence.
> There is no run-time registration.

Reference: [Hooks and timelines](../basics/timeline.md).
