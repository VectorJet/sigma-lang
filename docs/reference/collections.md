# Collections (`std::collections`)

A collection takes its allocator as a value. A collection without one is an
inline array or slice. The generic constructors live in one module per
container, so a program imports only what it uses.

## Modules

| Module | Constructor | Shape |
|---|---|---|
| `vector` | `vector_new[T][alloc]` | growable array |
| `hashmap` | `hashmap_i64[...]`, `hashmap_str[...]` | key-value map |
| `hashset` | `hashset_i64[...]`, `hashset_str[...]` | set |
| `stringmap` | `stringmap[...]` | `str` to `i64` map |
| `stack` | `stack_new[T][alloc]` | LIFO |
| `queue` | `queue_new[T][alloc]` | FIFO |
| `ring` | `ring_new[T][alloc]` | fixed-capacity ring |
| `tree` | `tree_i64[...]`, `tree_str[...]` | ordered tree |
| `text` | `text::concat`, `text::join`, `text::builder_new` | owned strings |

## Rules

- The allocator is the first value: `vector_new[i64][heap::default_allocator[]]`.
  A collection does not reach for a global heap.
- A container owns its storage. A copy is not made implicitly; passing it by
  value copies the header, and two headers over one block are a bug the
  checker cannot see. Pass `noescape ptr[T]` or move the value.
- Growth has no special syntax, but its cost is explicit: `push` may
  allocate, and that allocation may fail. The fallible operations return `T!E`.
- A `vector` has `push`, `get`, `count`, and `is_empty`. `get` is bounds
  checked (R001). `count` reads the element count, not the capacity.
- A `stringmap` has `put`, `get_or`, `has`, and `count`. `get_or` takes the
  default, so a missing key needs no match.
- A `hashmap` and `hashset` take a `str` or `i64` key through their
  constructor; there is no user hash function in the current library.
- A `text::builder` takes an allocator, and its `to_owned` returns an owned
  `str` or an allocation error.
- Freeing is a call on the module: `text::free[s]`. A container has a
  `deinit`-style op in its module; there is no hidden destructor.
- A map iteration order is not specified. A `tree` iterates in key order; a
  `vector` in index order.

## Example

```sigma run title="A growable vector"
use[std::io];
use[std::alloc::heap];
use[vector_new from std::collections::vector];

func main[] {
    mut xs = vector_new[i64][heap::default_allocator[]];
    over[i = 0 until 5] {
        xs.push[i * i];
    };
    mut sum: i64 = 0;
    over[i = 0 until xs.count[]] {
        set sum += xs.get[i];
    };
    io::print[xs.count[], " ", xs.get[4], " ", sum, "\n"];
}
```

```text expect=0
5 16 30
```

> **Lowering.** A vector is `{ ptr, len, cap }` plus the allocator value.
> `push` checks `len == cap`, calls the allocator's `resize` on the block,
> then stores the element. `get` is `chk bounds` plus a load. A hashmap is an
> open-addressed table; a tree is a node store with `own` children. Every
> operation is an ordinary call.
