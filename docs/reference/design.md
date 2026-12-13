# Design notes

This page records the reasons behind the rules stated elsewhere in the
reference. Feature pages state rules only; the reasoning is collected here.
The book (`docs/book/`) treats the same choices in more depth and also
records planned work, while this reference covers only what the current
compiler accepts.

The language follows a small set of principles:

- Every allocation, system call, and copy appears in the source or in a
  lowering note. Taking a slice copies nothing, and joining `str` values
  allocates only through an explicit library call.
- Arithmetic is checked by default. `+` traps on overflow, `+%` wraps, and
  `+|` saturates; the wrapping form must be requested.
- Errors are values. `T!E` is a tagged union, and `?` and `catch` desugar to
  `match`. Because the language has no unwinding, there is no cleanup frame
  to reason about.
- Pointer provenance is a compile-time property. A pointer is one word, and
  the compiler derives its safety guarantees from the storage the pointer
  came from rather than from metadata carried at run time.
- The reference is executable. Every runnable block is compiled and run by
  `tools/tasks/reference.sigs`, so a rule that cannot be demonstrated by an
  example cannot be stated here.
- The runtime is small. A hosted program contains `_start`, its system
  calls, and whichever allocator it requests. The standard library is
  written in Sigma and does not wrap a C runtime.

## Brackets for every list

Every list in Sigma is enclosed in square brackets: parameters, arguments,
type arguments, array dimensions, loop headers, conditions, patterns, and
attributes. A reader therefore sees one shape throughout, and an empty list
is written explicitly, as in `main[]` or `f[]`.

- A call cannot be mistaken for a grouping: `f[x]` is a call, and `(a + b)`
  is arithmetic.
- A generic parameter list is a second bracket group placed before the
  parameter list, as in `id[T][x: T]`. Position, rather than a keyword,
  distinguishes the two groups.
- Type application is written like function application: `array[u8, 4]`
  constructs a type in the same way that `f[a, b]` calls a function.
- Signatures contain more brackets as a result. In exchange, each kind of
  list has a single spelling and no precedence ambiguity.

## Checked by default

Overflow, division by zero, a narrowing cast that does not fit, and an
out-of-range index all trap unless the source requests otherwise. The
spelling for the exceptional case is short and local: `+%` wraps, `as`
narrows, and `deref` reads raw memory.

- A trap report names the operation and the check that failed.
- The compiler removes a check only when it can prove the check
  unnecessary; no separate annotation is required.
- A build may change the policy, for example with `-C bounds-check=off`,
  and the change appears in the command line or in `SIGMA.toml`.

## Visible cost

A Sigma program allocates only where the source asks it to. Taking a slice
copies nothing. Joining `str` values requires `std::collections::text` and
an allocator, and a vector requires a constructor that receives an allocator
value. A region frees all of its allocations together, at a point the source
names.

- A local array occupies stack storage, and a global occupies static
  storage.
- A heap block has exactly one owner. The language uses neither reference
  counting nor a garbage collector.
- A call is direct unless the source takes a function pointer or an
  interface value, in which case the indirect call is written in the
  source.
- The standard library is implemented in Sigma.

## Errors without unwinding

`T!E` is a tagged union, and `?` and `catch` are forms of `match`. A failing
function returns a value; no stack walk takes place.

- The error set appears in the function's signature. There is no hidden
  global error state.
- `errdefer` is the only cleanup hook, and it runs only on the error path.
- Since no runtime cleanup frame exists, a pointer's lifetime does not
  depend on one. The same escape rules apply on the success and error
  paths.

## Provenance

A pointer is one word. Its safety follows from the compiler's knowledge of
the storage it was derived from; no tag is stored beside it.

- Passing a pointer allocates no descriptor.
- Returning a pointer to a local variable is rejected at compile time.
- A slice occupies two words because it needs both an address and a length.
  A pointer needs only the address.
- An interface value occupies two words because dynamic dispatch requires
  its op table. A generic call is direct and carries no such cost.

## One ABI

Sigma uses the platform's C ABI for its own calls. A function pointer, an
exported function, and a C function share one calling convention, so the
C boundary is a matter of declaration and needs no marshalling layer.

- A `str` or slice is passed as two words at every call, including calls
  between Sigma functions.
- A large store is passed by hidden pointer at every call.
- A closure passes its environment as a hidden argument. It is the only
  callable form that has no C equivalent.

## Costs of these rules

The rules above have costs:

- Signatures carry more brackets and explicit types than in languages that
  infer them.
- Library code must pass allocators and free memory explicitly.
- Some programs are rejected for escaping pointers that a garbage-collected
  language would accept.
- The reference must be kept consistent with the compiler. The gate that
  runs every example enforces this.

In return, a program's memory use, calls, and failure paths are visible at
the point where they occur.
