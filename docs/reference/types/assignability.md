# Type equality and assignability

Assignment, argument passing, and return all use one assignability relation.
It is checked before lowering and has no runtime component.

## Equality

Two types are equal when they are built by the same constructor with equal
arguments, after aliases are expanded.

- `i64` and `int[signed=1, width=64]` are equal.
- `Point` and `array[i64, 2]` are equal when `type Point = array[i64, 2]`.
- `ptr[u8]`, `ptr[u8][4]`, and `ptr[u8][8]` are equal: the extent is accepted
  but not retained.
- `str` and `slice[u8]` are different types, even though both are a pointer
  and a length.
- Two stores with the same fields are different named types. A store is
  nominal, not structural.
- Two function types are equal when every parameter type and the result are
  equal. Function parameter names do not matter.
- Two closure types follow the same signature rule.

## Assignability

A value of type `S` is assignable to a slot of type `T` when:

1. `S` and `T` are equal.
2. `S` is an integer that widens to `T`: `i8` to `i16`/`i32`/`i64`, `u8` to
   `u16`/`u32`/`u64`, and so on. Signed and unsigned do not mix implicitly.
3. `S` is `f32` and `T` is `f64`. An integer variable does not become a float
   by itself: write `n as f64`. A literal such as `3` does fit a float slot.
4. `T` is a meta-type and `S` is one of its members. This is how a `num`
   parameter accepts `i64` and `f64`.
5. `S` is a union member and `T` is a union that contains it. Widening a
   union is allowed; narrowing needs `as` or `match`.
6. `S` is an errset whose variants are a subset of `T`'s. `Result[T, E]`
   propagates from a smaller errset to a larger one.
7. `T` is `ptr[U] | null` and `S` is `ptr[U]`, or the reverse with an
   explicit `as`. A plain pointer may hold `null`; the union states that
   this is expected.

Everything else is S004 or S006. Narrowing needs `as` and is checked at run
time (R013).

## Rules

- An array decays to a pointer when passed to a pointer parameter (W012).
  It does not decay in an assignment.
- A slice does not covary: `slice[Derived]` is not assignable to
  `slice[Base]`, even for stores that would otherwise be related.
- `own ptr[T]` moves; it is assignable to a parameter of the same type, once.
- `noescape` and `inout` are parameter modes, not part of the type. They do
  not appear in equality.
- A literal takes the type of its slot when it fits. An integer literal in
  a `u8` slot is a `u8`; a value that does not fit is S005.
- A `null` literal needs a slot that names a nullable type. Without one it
  is S046.

> **Lowering.** Assignability is resolved during checking. A widening integer
> conversion becomes `zext` or `sext`, and `f32` to `f64` becomes `fcvt`. Equal
> types assign with no instruction beyond a copy.
