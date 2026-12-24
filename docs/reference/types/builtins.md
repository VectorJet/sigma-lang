# Builtins

Builtins are names the compiler knows. They are not declared in a module and
cannot be shadowed. Most fold at compile time.

## Table

| Builtin | Result | Rule |
|---|---|---|
| `len[x]` | `u64` | array length, slice length, or string byte length |
| `sizeof(T)` or `sizeof[T]` | `u64` | storage size in bytes |
| `addr[x]`, `&x` | `ptr[T]` | address of a place |
| `deref[p]` | `T` | load or store of `sizeof(T)` bytes |
| `@typeInfo[T].size` | `u64` | size in bytes |
| `@typeInfo[T].align` | `u64` | alignment in bytes |
| `@typeInfo[T].kind` | meta value | store kind or type kind |
| `@typeInfo[T].family` | meta value | meta-type family |
| `@typeInfo[T].name` | `str` | the type's name |
| `typeof T` | meta value | the family of `T` |
| `@widthOf[T]` | `i64` | bit width of an integer type |
| `@minVal[T]`, `@maxVal[T]` | `T` | the exact range bounds |
| `@fits[T][v]` | `bool` | whether constant `v` fits `T` |
| `@compileLog[...]` | nothing | print values during compilation |
| `@tagName[v]` | `str` | active variant name of an enum, union, or errset |
| `@typeName[v]` | `str` | name of `v`'s type |
| `@fieldNames[S]` | `array[str, N]` | a store's field names |
| `@fields[S]` | `array[FieldInfo, N]` | a store's field descriptions |
| `@hasOp[T, "name"]` | `bool` | whether store `T` declares op `name` |
| `@embedFile[path]` | `str` | file content at compile time |
| `@line[]` | `i64` | current line |
| `@file[]` | `str` | current file |
| `@ast { ... }` | AST node | parse a block for splicing |
| `@make_store[...]` | AST node | generate a store from a spec |
| `@comptime { ... }` | compile-time value | run a block during checking |
| `@ctx[]` | context fields | toolchain facts at compile time; see [Compile-time context](../comptime/ctx.md) |
| `@decls[]` | declaration list | the declarations a compiler-event listener sees |

## Rules

- `len["abc"]` counts bytes, not characters. UTF-8 text is a byte string.
- `sizeof` includes the padding an aggregate needs. It is a compile-time
  constant.
- `@fits` takes a type in its first brackets and a constant in its second.
  A non-constant value is a compile-time error.
- `@compileLog` prints during compilation. It is a debugging aid and produces
  no runtime code.
- `@typeInfo` and `typeof` are compile-time only. They do not create a runtime
  type object.
- `addr` needs a place. `addr[1 + 2]` is C020/S006; bind the value first.

## Example

```sigma run title="len, sizeof and width builtins"
use[std::io];

func main[] {
    const ok = @fits[u8][255];
    io::print[len["sigma"], " ", sizeof(i64), " ", @widthOf[u32], " ", ok, "\n"];
}
```

```text expect=0
5 8 32 true
```

> **Lowering.** `len`, `sizeof`, `@widthOf`, `@minVal`, `@maxVal`, and
> `@fits` fold to constants and emit no code. `addr` and `deref` become
> `alloca`, `load`, and `store`. `@typeInfo` and `typeof` leave nothing in
> the program.
