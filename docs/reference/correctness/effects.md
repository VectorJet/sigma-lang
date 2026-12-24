# Effects and purity

A declaration may state what it does to the world. The checker uses that
statement: a pure call may fold at compile time, and a caller may assume a
`readonly` call changes nothing.

Detailed description: [`effect`, `handle` and `with`](../concepts/effects.md),
[`isolated`](../concepts/isolated.md).

## Markers

| Marker | Meaning |
|---|---|
| `pure` | no writes, no I/O, no impure call; folds with CTV arguments |
| `readonly` | reads state but writes nothing |
| `effect[A, B]` | the function does at most these effects |
| `@unsafe` | the function needs the unsafe capability |
| `defaults[NAME]` | applies a declaration to a module's functions |

## Rules

- `pure func` may not `set`, call an impure function, or perform I/O. A
  violation is S006 at the offending statement.
- A pure call with compile-time arguments folds during checking. A pure call
  with runtime arguments emits ordinary code; purity is a permission, not a
  requirement to fold.
- `readonly` may read a global or a store field. It may not write. Two
  `readonly` calls with the same arguments return the same value if nothing
  else wrote in between.
- `effect[...]` is an upper bound that the checker holds the body to; going
  beyond it is S125. A caller that requires a pure callee rejects it.
- `defaults[...]` at module scope applies markers to the module's functions,
  so a group of declarations need not repeat them.
- An `op` may be pure, readonly, or effectful. Its `self` mode is separate:
  `inout` means it may change the receiver.
- Purity is not inferred from the body for a public declaration. State it,
  and the checker enforces it.
- `@unsafe` is a capability and is separate from effects. A pure function cannot call an
  unsafe function without the capability, and the unsafe block makes the
  cost visible.

> **Lowering.** Markers are compile-time facts. They select folding and
> checking; they emit no code and add no field. A pure instantiation of a
> generic is shared only when the body is identical for the type arguments.

## Combinations

| Declaration | May read | May write | May do I/O | Folds with CTV |
|---|---|---|---|---|
| plain `func` | yes | yes | yes | no |
| `readonly func` | yes | no | no | no |
| `pure func` | no | no | no | yes |
| `pure readonly func` | yes | no | no | no |
| `effect[io] func` | yes | yes | yes | no |
| `@unsafe func` | yes | yes | yes | no |

- A `pure` marker is the strongest claim. Do not add it to a function that
  reads a global; the checker rejects the read.
- `@unsafe` is a capability requirement, not permission to skip the effect
  rules. An unsafe function may still be `pure` if it only does raw reads.

## Callers and instantiation

- A pure function may call only pure functions. A readonly function may
  call pure and readonly functions.
- A generic instantiation keeps the declaration's marker. `id[T]` marked
  `pure` is pure for every `T`, and a type argument's ops do not change that.
- An op's marker is checked at the call through the receiver's type. A pure
  op called on a type whose implementation writes is a contradiction the
  checker rejects at the call.
- `defaults[pure]` applies to every function in the module that has no
  marker of its own. A function with a marker keeps it.

## Effect sets

Every function has a set of effects: its own and those of what it calls. The
compiler infers it, so nothing has to be written.

| Effect | Meaning |
|---|---|
| `state` | reads or writes a mutable global |
| `io` | reads or writes a stream or device |
| `fs`, `net`, `proc` | files, network, processes; each includes `io` |
| `env`, `time`, `random`, `thread` | environment, clocks, entropy, threads |
| `alloc` | takes memory from the heap or the system |
| `ffi`, `raw` | foreign or raw code that declares nothing |
| `none` | the empty set |

- `effect audit = [io, fs];` declares a marker effect. It is a module member,
  and including it includes what it lists. An unknown name is C020.
- A function used as a value, a closure, or a store passed as an interface
  has its effects where the value is made. A call through a value adds none,
  and a function type takes no `effect[...]`.
- On an `@asm`, `@sigil` or foreign function `effect[...]` is believed. In an
  `@unsafe { }` block the function's own clause is believed.
- An import can limit a module to some effects; see
  [Capability imports](../basics/modules.md#capability-imports).

## Operations and handlers

```sigma
use[std::io];

effect config {
    op get[key: i64] return[i64];
    abort op missing[key: i64] return[i64];
}

effect[config] func port[key: i64] return[i64] {
    if[key > 9] { return config.missing[key]; };
    return config.get[key] + 8000;
}

func main[] {
    expr p = handle { port[4] } with {
        config.get[key]     => { resume key * 10; },
        config.missing[key] => { 0 },
    };
    io::print[p, "\n"];
}
```

- `E.op[...]` runs the arm of the innermost handler of `E` among the callers.
  The arm itself runs outside that handler.
- The arms cover every operation of an effect they name, and use the locals
  around the `handle`. A mismatch is S127.
- `resume v;` ends the arm and is the operation's result. It runs once, and
  only in an arm (S128). An arm of a plain `op` always resumes.
- An arm of an `abort op` may end in a value instead: the value of the
  `handle`. The functions it leaves run `defer` and `errdefer`.
- A function that uses an effect with an `abort op` lists it in
  `effect[...]`; a closure or a `defer` cannot let one out (S129).
- An effect with operations is handled before `main`. A function that needs a
  handler is called by name, not used as a value; a closure may use one only
  when passed to a `noescape` parameter (S126).
- An arm cannot move a captured value (S127).

> **Lowering.** A handler is a record in the `handle`'s frame, passed to the
> functions that use the effect as a hidden argument. An operation is an
> indirect call; a call that may abort is followed by one test. There is no
> allocation, and code without operations is unchanged.
