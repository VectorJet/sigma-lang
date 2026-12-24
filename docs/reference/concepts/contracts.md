# `pre`, `post`, `inv` and `pred`: contracts

A contract states a condition that must hold at a defined point of a program. The
compiler proves the condition where it can. Otherwise the condition is checked at
run time, and a violation traps R011.

| Clause | States | Checked |
|---|---|---|
| `pre[c]` | an obligation of the caller | at each call |
| `post[c]` | a guarantee of the function | at each return |
| `inv[c]` | a property of a store or a loop | after each operation or iteration |
| `pred` | a named condition that refines a type | where a value acquires the type |

## Preconditions

A `pre` clause precedes the declaration and refers to the parameters:

```sigma run title="A precondition"
use[std::io];

pre[count > 0]
func average[sum: i64, count: i64] return[i64] {
    return sum / count;
}

func main[] {
    io::print[average[90, 4], "\n"];
}
```

```text expect=0
22
```

A call whose arguments are known to violate the condition is rejected at compile
time:

```text
average[90, 0];

error[S081]: Contract violation: a precondition of 'average' cannot be satisfied
             with these arguments
```

A violation that depends on run-time values terminates the program at the call,
with status 11:

```sigma run title="A violation at run time"
use[std::io];

pre[count > 0]
func average[sum: i64, count: i64] return[i64] {
    return sum / count;
}

func main[] {
    mut count = 3;
    over[i = 0 until 3] { set count -= 1; };
    io::print["before\n"];
    io::print[average[90, count], "\n"];
}
```

```text expect=11
before
```

## Postconditions

In a `post` clause, `result` denotes the returned value:

```sigma run title="Postconditions"
use[std::io];

post[result >= 0]
post[result == x || result == 0 - x]
func distance[x: i64] return[i64] {
    if[x < 0] { return 0 - x; };
    return x;
}

func main[] {
    io::print[distance[-5], " ", distance[5], "\n"];
}
```

```text expect=0
5 5
```

In the contract of an operation, `old[e]` denotes the value of `e` on entry:

```sigma run title="old in a postcondition"
use[std::io];

store Counter {
    mut value: i64 = 0;

    pre[by > 0]
    post[self.value == old[self.value] + by]
    op advance[self: Counter, by: i64] {
        set self.value += by;
    }
}

func main[] {
    mut c = Counter[];
    c.advance[3];
    c.advance[4];
    io::print[c.value, "\n"];
}
```

```text expect=0
7
```

## Store invariants

An `inv` clause in a store states a condition over its fields. It is checked at
construction and after each operation:

```sigma run title="A store invariant"
use[std::io];

store Range {
    mut low: i64;
    mut high: i64;
    inv[low <= high];

    op size[self: Range] return[i64] { return self.high - self.low; }
    op shrink[self: Range, by: i64] {
        set self.low += by;
        set self.high -= by;
    }
}

func main[] {
    mut r = Range[low = 0, high = 10];
    r.shrink[3];
    io::print[r.size[], "\n"];
    r.shrink[3];
    io::print["not reached\n"];
}
```

```text expect=11
4
```

The second call of `shrink` violates the invariant and terminates the program at
that operation. Every other operation of `Range` may assume `low <= high`.

Loop invariants are described under [`limit`](limit.md#loop-invariants).

## Predicates and refined types

A `pred` declares a named condition. Applied to a type, it forms a refined type:

```sigma run title="A refined type"
use[std::io];

pred percent[n: i64] = n >= 0 && n <= 100;

func bar[p: percent[i64]] {
    over[i = 0 until 10] {
        io::print[match i * 10 < p { true => "#", false => "." }];
    };
    io::print["\n"];
}

func main[] {
    bar[70];
    bar[25];
}
```

```text expect=0
#######...
###.......
```

`percent[i64]` is the type of `i64` values that satisfy `percent`. The call
`bar[250]` is rejected at compile time. A value that is not known at compile time
is checked where it is converted to the refined type.

The predicates `positive`, `nonnegative`, `even`, `odd`, and `prime` are
predefined for integers, and `ascii`, `nonempty`, `printable`, and `utf8_valid`
for text. A predicate may also be written before the type, as in
`positive i64`.

## Contracts and errors

A contract expresses a condition whose violation is a defect in the program. A
condition that can fail in a correct program, such as the validity of external
input, must be tested with [`guard`](guard.md) and reported as an
[error](result.md).

## Rules

- A condition is of type `bool` and has no side effects. It may call only `pure`
  functions (S080).
- A declaration may have several clauses of one kind. The diagnostic identifies
  the clause that was violated.
- `@unsafe contract_off` before a declaration removes its run-time checks.

> **Lowering.** A proved condition emits no code. An unproved condition is a test
> and a branch to a trap.

Reference: [Contracts and refinements](../correctness/contracts.md).
