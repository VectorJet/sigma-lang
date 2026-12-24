# Hooks and timelines

A program has one execution graph: steps and "runs before" edges. Hooks and a
timeline are two ways to write that graph. `mixed` module initialization is
the third.

Detailed description: [`before`, `after` and `timeline`](../concepts/timeline.md).

## Syntax

```text
hook     := "func" name "[" "]" "->" ( "before" | "after" ) "[" "main" "]" block
         | "@" ( "before" | "after" ) "[" "main" "]" "func" name "[" "]" block
timeline := "timeline" "{" { name "[" "]" ";" } "}"
```

## Rules

- `-> before[main]` runs the function before `main`; `-> after[main]` runs it
  after `main`. A hook has no parameters and no return value.
- `@before[main]` and `@after[main]` on the line before are the same
  declarations. Use one form in a file.
- A timeline runs exactly its entries, in order. An entry listed twice runs
  twice.
- A hook that the timeline does not list still runs around `main`.
- A program has at most one timeline, in the root module (C048).
- A `functional` root must declare a timeline; `classic` and `mixed` roots
  may omit it.
- Edges must be acyclic. A cycle is C043 and names the functions in it.
- Stating one edge twice (a hook plus a timeline entry with the same order) is
  C044: state each ordering once.
- Top-level initialization in a `mixed` module adds one step per module,
  ordered by `use` dependencies, before `main`.
- A hook runs before the process exit path, so its output is flushed by its
  own writes. There is no atexit list.

## Example

```sigma run title="Running code before and after main"
use[std::io];

func setup[] -> before[main] {
    io::out["setup\n"];
}

func cleanup[] -> after[main] {
    io::out["cleanup\n"];
}

func main[] return[i64] {
    io::out["main\n"];
    return 3;
}
```

```text expect=3
setup
main
cleanup
```

The exit status is still `main`'s `3`. A timeline can replace the implicit
order:

```sigma compile
use[std::io];

func init[] {
    io::out["init\n"];
}

func report[] {
    io::out["report\n"];
}

func main[] {
    io::out["main\n"];
}

timeline {
    init[];
    main[];
    report[];
    report[];
}
```

> **Lowering.** The compiler builds one graph of calls and initialization
> steps, checks it, and emits `_start` as a sequence through that graph. A
> hook is a direct call; nothing is registered at run time. A timeline has no runtime
> table; its order is the emitted order.

## The `@` spelling

A hook may be written with `@` after the declaration, and a hook may attach
to another hook. Each hook is a step in the graph.

```sigma run
use[std::io];

func prep[] -> before[setup] {
    io::print["prep "];
}

@before[main]
func setup[] {
    io::print["setup "];
}

func cleanup[] @after[main] {
    io::print["bye\n"];
}

func main[] {
    io::print["main "];
}
```

```text expect=0
prep setup main bye
```

- `prep -> before[setup]` runs before the `setup` hook, which runs before
  `main`. The graph orders all three.
- `@before[main]` before the declaration and `@after[main]` after it are the
  same edges. Use one position in a file.
- A hook target is a function, not only `main`. `before[setup]` is allowed.
- A cycle such as `a` before `b` and `b` before `a` is C043.

## Functional mode

A root module may declare `mode[functional]`. It has no `main`; its timeline
is the entry. The graph starts at the first entry and runs each entry in
order.

```sigma run
mode[functional];
use[std::io];

func stage[n: i64] {
    io::print["step ", n, "\n"];
}

timeline {
    stage[1];
    stage[2];
}
```

```text expect=0
step 1
step 2
```

- A `functional` root must have a timeline. Without one it has no entry.
- `main` in a `functional` module is S051. `main` belongs to `classic` and
  `mixed` roots.
- A timeline entry is a call with constant arguments. The arguments are
  evaluated in the caller's context and the call runs in order.
- `mode[classic]` is the default: `main` and no top-level statements. A
  top-level statement is C047 until the module writes `mode[mixed];`.
- `mode[mixed]` allows top-level statements, `main`, and optional hooks.
