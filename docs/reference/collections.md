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

## Maps and sets

| Type | Constructor | Key |
|---|---|---|
| map | `hashmap_i64[V][alloc]`, `hashmap_str[V][alloc]` | `i64` or `str` |
| set | `hashset_i64[alloc]`, `hashset_str[alloc]` | `i64` or `str` |
| map | `stringmap[alloc]` | `str`, value `i64` |

A map and a set grow through the allocator, so their insertions return
`T!E`:

- `m.put[key, value]` returns `Ok[was_present]`. It replaces an existing
  value and keeps the count.
- `m.get_or[key, default]` returns the value or the default. `m.contains[key]`
  is a `bool`. `m.get_ptr[key]` returns a pointer to the value, or `0` when
  the key is absent.
- `m.remove[key]` returns `true` when it removed the key.
- `s.insert[value]` returns `Ok[fresh]`. `s.contains[value]` is a `bool`, and
  `s.remove[value]` returns `true` when it removed the value.
- `count` is the number of entries. `clear` keeps the allocation and empties
  the table; `deinit` frees it.
- A map's iteration order is not specified. `next_slot[i]` and `key_at[slot]`
  visit each entry once; the order may change after an insertion.
- A set stores membership only. To change the value behind a key, use a map.

```sigma run title="A map and a set"
use[std::io];
use[std::alloc::heap];
use[hashmap_i64 from std::collections::hashmap];
use[hashset_i64 from std::collections::hashset];

func main[] {
    mut m = hashmap_i64[i64][heap::default_allocator[]];
    m.put[7, 70];
    m.put[9, 90];
    io::print[m.count[], " ", m.get_or[7, 0], " ", m.get_or[8, 0 - 1], "\n"];
    mut s = hashset_i64[heap::default_allocator[]];
    s.insert[3];
    s.insert[3];
    io::print[s.count[], " ", s.contains[3], " ", s.contains[4], "\n"];
}
```

```text expect=0
2 70 -1
1 true false
```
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
