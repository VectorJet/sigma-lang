# Contracts and refinements

A predicate is a named compile-time test. A refinement type attaches one to
a base type. A constant is proven at compile time; a runtime value gets a
checked assertion.

Detailed description: [`pre`, `post`, `inv` and `pred`](../concepts/contracts.md).

## Syntax

```text
predicate := ( "pred" | "predicate" ) name "[" name ":" type "]" "=" expr ";"
refined   := predicate-name "[" type "]"
adjective := predicate-name type          // e.g. prime i64
```

## Rules

- A predicate body is a pure `bool` expression. It may call other predicates.
- `even[i64]` is the type "an `i64` that satisfies `even`". Assigning a
  constant that does not satisfy it is a compile-time error.
- Assigning a runtime value to a refined slot inserts a check. A failed
  check traps R011.
- A refined parameter is a precondition; a refined return is a postcondition.
  The compiler checks both at the boundary.
- Built-in refinements exist for integers and strings: `positive`,
  `nonnegative`, `even`, `odd`, `prime`, and `ascii`, `nonempty`,
  `printable`, `utf8_valid` for text.
- The adjective form `prime i64` is the same type as `prime[i64]`.
- Refinements do not change layout. A refined `i64` is still eight bytes.
- A predicate used on a compile-time value runs in the CTE interpreter. It
  must terminate within the operation budget.

## Example

```sigma run title="Refinement types"
use[std::io];

predicate Positive[x: i64] = x > 0;
pred even[n: i64] = n % 2 == 0;

func half[n: even[i64]] return[i64] {
    return n / 2;
}

func main[] {
    const p: prime[i64] = 7;
    mut e: even[i64] = 4;
    set e = 12;
    io::print[p, " ", half[e], "\n"];
}
```

```text expect=0
7 6
```

> **Lowering.** A proven constant emits nothing. A runtime refinement check
> is a test of the predicate, followed by a trap.
> The refined type itself has the base type's layout.

## Invariants

An invariant is a condition that holds on entry and after every change. A
store declares one with `inv[...]` in its body; a loop declares one after its
header.

```text
store S {
    ...
    inv[condition];
}

limit[cond][step]
inv[condition]
{ ... }
```

- Each store `inv` becomes a postcondition on every op of the store. Every
  mutation of an instance is checked against it.
- Construction is checked too. A literal whose values are known and violate
  an invariant is rejected at compile time; otherwise it is guarded at run
  time.
- The checker proves an invariant at compile time where it can. An invariant
  it cannot discharge is a runtime check, and a failure traps R011.
- `invariant[...]` is the same form as `inv[...]`.
- A loop invariant is checked on entry and after each iteration. Inside the
  body it is a fact the checker may use, for example to remove a bounds
  check.
- An invariant on a loop follows the loop header and comes before its body.
- A store invariant may name only the store's fields. A loop invariant may
  name the bindings in scope at the loop.

```sigma run title="Store and loop invariants"
use[std::io];

store account {
    mut balance: i64;
    inv[balance >= 0];
    op deposit[self: account, x: i64] {
        set self.balance += x;
    }
    op withdraw[self: account, x: i64] {
        set self.balance -= x;
    }
}

func main[] {
    mut a = account[balance = 50];
    a.deposit[40];
    a.withdraw[20];
    io::print[a.balance, " "];
    mut n: i64 = 10;
    mut i: i64 = 0;
    limit[i < n][i += 1]
    inv[0 <= i]
    inv[i <= n]
    {
    };
    io::print[i, "\n"];
}
```

```text expect=0
70 10
```

> **Lowering.** A proved invariant emits nothing. A checked store invariant
> is a condition after the op's body, before the function returns; a checked
> loop invariant sits at the loop header. Both trap R011 on failure.

## Preconditions and postconditions

```text
pre[condition]                 // one or more, before the declaration
post[condition]                // after the declaration
func f[x: T] return[i64]       // `result` names the return value
func f[x: T] return[out: i64]  // a named result, for post[out >= 0]
op f[self: T, x: U] ...        // old[place] reads the value on entry
```

- `pre[...]` states what the caller must provide. `post[...]` states what
  the function guarantees. Both are pure `bool` expressions.
- `result` is the returned value in a `post`. A named result writes the name
  instead: `return[out: i64]` with `post[out >= 0]`.
- `old[x]` is the value of `x` when the function was entered. It is allowed
  only in a postcondition, and it names a place that the function may write,
  such as `self.value`.
- A contract may call a `pure` function. A call that writes or does I/O is
  S080.
- The checker proves a constant contract at compile time. A runtime value
  gets a check; a failure traps R011.
- `@unsafe contract_off` on a declaration disables its runtime contract
  checks. The conditions stay in the source and the checker still sees them.
- Under `-Z deny-unchecked`, an unprovable contract without a runtime check
  is S084.
- A contract is not inherited by a function that calls the guarded one. Each
  boundary states its own.

## Example

```sigma run title="Pre- and postconditions"
use[std::io];

pre[x >= 0]
pre[x <= 100]
post[result >= 0]
func clamp_sq[x: i64] return[i64] {
    return x / 3 + 1;
}

post[result > 0]
func abs1[x: i64] return[i64] {
    if[x < 0] {
        return 0 - x;
    };
    return x;
}

func main[] {
    io::print[clamp_sq[18], " ", abs1[-3], " ", abs1[9], "\n"];
}
```

```text expect=0
7 3 9
```

An op can relate the new state to the old:

```sigma run title="Contracts on a store operation"
use[std::io];

pure func positive[x: i64] return[bool] {
    return x > 0;
}

store counter {
    mut value: i64;
    pre[positive[x]]
    post[self.value == old[self.value] + x]
    op increment[self: counter, x: i64] {
        set self.value += x;
    }
}

func main[] {
    mut c = counter[value = 5];
    c.increment[7];
    io::print[c.value, "\n"];
}
```

```text expect=0
12
```
