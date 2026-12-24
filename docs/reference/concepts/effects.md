# `effect`, `handle` and `with`: effects

An effect is an interaction of a function with state outside its parameters and
result, such as output, file access, or a change to a global. The compiler
computes the set of effects of every function. The set serves three purposes: a
declaration may bound it, an import may restrict it, and a program may define
effects of its own whose meaning is supplied by the caller.

## Inferred effects

The effects of a function are those of its body and of every function it calls.
No annotation is required.

| Effect | Meaning |
|---|---|
| `io` | reads or writes a stream |
| `fs`, `net`, `proc` | uses files, the network, or processes |
| `state` | reads or writes a mutable global |
| `alloc` | allocates memory |
| `time`, `random`, `env`, `thread` | uses the clock, entropy, the environment, or threads |
| `none` | the empty set |

## Declared bounds

An `effect` clause declares an upper bound:

```sigma run title="Declared effects"
use[std::io];

effect[none] func tax[cents: i64] return[i64] {
    return cents * 19 / 100;
}

effect[io] func show_price[cents: i64] {
    io::print[cents + tax[cents], "\n"];
}

func main[] {
    show_price[1000];
}
```

```text expect=0
1190
```

A body that exceeds the bound is rejected:

```text
error[S125]: 'tax' declares effect[none] but this has io
```

A `pure func` has no effects and may be evaluated at compile time when its
arguments are known.

## Restricted imports

A `with` clause on an import limits the effects that the imported module may have
on behalf of the importer:

```sigma run title="A restricted import"
use[std::io with io];
use[std::core::strings with none];

func main[] {
    io::print[strings::trim["  tidy  "], "\n"];
}
```

```text expect=0
tidy
```

A call that exceeds the granted effects is C066, and the diagnostic lists the
chain of calls. `defaults[capabilities];` makes the clause mandatory for every
import of the module.

The restriction is verified on source code. It does not contain a module that
circumvents it with `@unsafe`.

## Effects with operations

An effect may declare operations. A function that performs an operation does not
determine its meaning; the nearest enclosing handler does:

```sigma run title="An effect with one operation"
use[std::io];

effect log {
    op say[text: str];
}

effect[log] func work[] {
    log.say["start"];
    log.say["finish"];
}

func main[] {
    handle { work[]; } with {
        log.say[text] => {
            io::print["[", text, "] "];
            resume;
        },
    };
    io::print["\n"];

    mut lines = 0;
    handle { work[]; } with {
        log.say[_text] => {
            set lines += 1;
            resume;
        },
    };
    io::print[lines, " lines\n"];
}
```

```text expect=0
[start] [finish] 
2 lines
```

The operation `log.say["start"]` is executed as follows:

1. `work` is suspended.
2. The arm for `log.say` of the innermost `handle` among the callers is executed.
   The arm may use the bindings of the function that contains it.
3. `resume;` ends the arm and continues `work` after the operation.

An operation may have a result. The arm supplies it as the operand of `resume`:

```sigma run title="An operation with a result"
use[std::io];

effect config {
    op get[key: str] return[i64];
}

effect[config] func area[] return[i64] {
    return config.get["width"] * config.get["height"];
}

func main[] {
    expr a = handle { area[] } with {
        config.get[key] => {
            resume match key { "width" => 6, "height" => 7, _ => 0 };
        },
    };
    io::print[a, "\n"];
}
```

```text expect=0
42
```

The functions between the handler and the operation do not pass the value as a
parameter.

## Aborting operations

The arm of an `abort op` may end with a value instead of `resume`. That value
becomes the value of the `handle` expression. The functions between the operation
and the handler are left, and their [`defer`](defer.md) statements execute:

```sigma run title="An aborting operation"
use[std::io];

effect parse {
    abort op fail[at: i64] return[i64];
}

effect[parse] func digit[b: u8, at: i64] return[i64] {
    if[b < b'0' || b > b'9'] { return parse.fail[at]; };
    return (b - b'0') as i64;
}

effect[parse, io] func number[s: str] return[i64] {
    defer io::print["(done) "];
    mut n = 0;
    over[i = 0 until s.len] { set n = n * 10 + digit[s[i], i as i64]; };
    return n;
}

func parse_or[s: str, other: i64] return[i64] {
    return handle { number[s] } with {
        parse.fail[_at] => { other },
    };
}

func main[] {
    io::print[parse_or["42", -1], "\n"];
    io::print[parse_or["4x", -1], "\n"];
}
```

```text expect=0
(done) 42
(done) -1
```

A function that uses such an effect must declare it. A call without an enclosing
handler is S126.

## Selection

| Purpose | Construct |
|---|---|
| report a failure to the caller | [`T!E`](result.md) |
| obtain a value or a decision from a distant caller | an effect with an operation |
| substitute a service in tests | an effect, or an [interface](interface.md) |
| guarantee the absence of effects | `effect[none]` or `pure` |

## Diagnostics

| Source | Result |
|---|---|
| a call whose effect has no handler | S126 |
| an arm of a plain `op` that does not end in `resume` | S127 |
| `resume` outside an arm | S128 |
| a function with a handled effect used as a value | S126 |

> **Lowering.** Declared effects emit no code. A handler is a record in the frame of
> its `handle`, passed as a hidden argument. An operation is an indirect call. No
> memory is allocated.

Reference: [Effects](../correctness/effects.md),
[Capability imports](../basics/modules.md#capability-imports).
