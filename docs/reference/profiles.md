# Resource profiles

A resource profile is a promise in a function's signature about what the
function may cost. It says whether the function can allocate, trap, recurse,
grow the stack without a bound, or take a time that depends on a secret.
The checker holds the body to the promise, and every call to a function that
does not promise as much is S119.

## Syntax

```text
profile-decl := "profile" name "=" "[" entry { "," entry } "]" ";"
entry        := "no_alloc" | "no_panic" | "no_recursion"
              | "bounded_stack" | "constant_time"
              | "public" "[" parameter { "," parameter } "]"
              | profile-name | integer
profile-use  := "@profile" "[" entry { "," entry } "]" declaration
```

`@profile[...]` goes before a function or a store `op`. A named profile is a
module member, so it can be exported and imported.

## Profiles

| Profile | Promise | Forbidden in the body |
|---|---|---|
| `no_alloc` | no heap allocation | a closure whose environment goes on the heap; one passed straight to a `noescape` parameter lives in the frame and is allowed |
| `no_panic` | no trap, check, or panic path | `panic[...]`; a `pre`/`post` contract or refinement checked at run time; checked `+ - * ^` and negation on integers (write `+% -% *%`); `/` and `%` by anything but a constant other than `0` and `-1`; an index not proven in bounds; a slice; `as` on a union or `any` |
| `no_recursion` | the function is in no call cycle | calling itself, or a call that closes a cycle among the unit's `no_recursion` functions |
| `bounded_stack` | a static stack bound exists | everything `no_recursion` forbids, and a call through a function value or closure |
| `constant_time` | no timing depends on a secret | a branch, loop condition, loop range, `match`, `and`/`or`, index, slice bound, `/`, `%`, or checked arithmetic whose value depends on a secret |

`bounded_stack` includes `no_recursion`. The profiles compose: a function may
promise several at once.

## Rules

- The call rule needs no whole-program analysis. A call must reach a function
  that promises at least the caller's profile. A callee in another module was
  checked against its own promise when that module was compiled.
- A call through a function value has no known profile and is S119 under any
  profile. `bounded_stack` also forbids it.
- An `@asm` or `@sigil` body is not checked. Its `@profile[...]` is the
  author's promise.
- Inside `@unsafe { }` a callee is not held to the profile. The block is where
  the author vouches for a foreign or unprofiled call. The body's own
  constructs are still checked.
- `public[...]` names parameters of the same function. It makes those
  parameters public to the `constant_time` analysis, so a length or index may
  steer control flow. It is not allowed in a named profile (S118).
- Under `constant_time` every parameter is secret except those in
  `public[...]`. For a scalar the value is secret. For a slice, pointer,
  array, or store the contents are secret and the address and `.len` are
  public.
- Secrecy flows to a fixed point: a binding from a secret value is secret, a
  secret stored through a place makes the memory behind its root secret, a
  load from secret memory is secret, and a call's result is secret when an
  argument is.
- A callee under `constant_time` need promise it only when the call passes a
  secret. A call on public values cannot make the caller's timing depend on a
  secret.
- A named profile may include another named profile. An include that reaches
  itself is S118.
- A generic instance gets the profile and clauses of its template.
- `@profile[...]` attaches only to a function or an op. It is S118 on another
  declaration.
- A profile is check-time only. It emits no code and adds no runtime cost.

## Example

```sigma run title="Resource profiles"
use[std::io];

profile isr = [no_alloc, no_panic, bounded_stack];

@profile[isr]
func step[frame: u32] return[u32] {
    return frame +% 1;
}

@profile[constant_time, no_alloc, public[n]]
func ct_eq[a: slice[u8], b: slice[u8], n: u64] return[bool] {
    mut d: u8  = 0;
    mut i: u64 = 0;
    limit[i < n && i < a.len && i < b.len] {
        set d = d | (a[i] ^^ b[i]);
        set i +%= 1;
    };
    return d == 0;
}

func main[] {
    expr a: array[u8, 3] = [1, 2, 3];
    expr b: array[u8, 3] = [1, 2, 4];
    io::print[step[41], " ", ct_eq[a[..], a[..], 3], " ", ct_eq[a[..], b[..], 3], "\n"];
}
```

```text expect=0
42 true false
```

`step` uses wrapping `+%`, because checked `+` would need a trap under
`no_panic`. `ct_eq` may branch on `n`, which is public, and must not branch on
the bytes of `a` or `b`, which are secret. The final `d == 0` is a value; an
`if[d == 0]` would be S123.

> **Lowering.** A profile is erased before sigIL. It changes only which
> functions are accepted, never the instructions in a function that passes.

## Diagnostics

| Code | Meaning |
|---|---|
| S118 | a profile entry is unknown, includes itself, or `public[...]` is misplaced |
| S119 | a call reaches a function that does not promise the caller's profile, or calls through a function value |
| S120 | a `no_alloc` function makes a closure with a heap environment |
| S121 | a `no_panic` function holds a trap, check, or panic path |
| S122 | a `no_recursion` function is in a call cycle |
| S123 | a `constant_time` function lets a secret steer control flow or variable-time arithmetic |

`no_panic` reports a contract at run time, because the check itself can trap.
Pass `@unsafe contract_off` or drop the contract when the function promises
`no_panic`.
