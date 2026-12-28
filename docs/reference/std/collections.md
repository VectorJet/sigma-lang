# Collections

`std::collections` provides growable containers. Each container receives an
[allocator](alloc.md) at construction and is released with `deinit[]`.

| Container | Constructor | Organization |
|---|---|---|
| vector | `vector_new[T][a]` | elements by position |
| hash map | `hashmap_str[V][a]`, `hashmap_i64[V][a]` | values by key |
| hash set | `hashset_str[a]`, `hashset_i64[a]` | distinct keys |
| tree | `tree_str[V][a]`, `tree_i64[V][a]` | values in key order |
| queue | `queue_new[T][a]` | insertion and removal at both ends |
| stack | `stack_new[T][a]` | last in, first out |
| ring | `ring_new[T][buffer, capacity]` | a fixed number of elements |
| string map | `stringmap` | `i64` values by text, with copied keys |

Constructors are imported by name: `use[vector_new from std::collections::vector];`.

The following rules apply to all containers:

- An operation that may allocate returns a result.
- Access outside the valid range, or removal from an empty container, terminates the
  program.
- Assignment of a container copies its header and not its elements. Only one of the
  copies may be modified or released.
- `clear[]` removes the elements and retains the memory.

## `std::collections::vector`

| Operation | Semantics |
|---|---|
| `push[v]?`, `pop[]`, `last[]` | access at the end |
| `get[i]`, `put[i, v]` | reads or replaces an element |
| `insert[i, v]?`, `remove_at[i]` | preserves the order and moves the following elements |
| `vector_sort[T][v]`, `vector_sort_by[T][v, less]` | functions, not operations; sort in place; see [`std::core::sort`](core.md#std-core-sort) |
| `swap_remove[i]` | removes in constant time and moves the last element to position `i` |
| `count[]`, `is_empty[]`, `reserve[n]?` | size and capacity |

```sigma run title="A vector of stores"
use[std::io];
use[std::alloc::heap];
use[vector_new from std::collections::vector];

store Task {
    title: str;
    mut done: bool = false;
}

func main[] return[i64!_] {
    mut tasks = vector_new[Task][heap::default_allocator[]];
    defer tasks.deinit[];
    tasks.push[Task[title = "write"]]?;
    tasks.push[Task[title = "test"]]?;

    mut first = tasks.get[0];
    set first.done = true;
    tasks.put[0, first];

    over[i = 0 until tasks.count[]] {
        expr t = tasks.get[i];
        io::print[t.title, " ", t.done, "\n"];
    };
    return Ok[0];
}
```

```text expect=0
write true
test false
```

`get` returns a copy. A modified copy is stored with `put`.

## `std::collections::hashmap`

| Operation | Semantics |
|---|---|
| `put[k, v]?` | inserts or replaces; the result is `true` for a new key |
| `get_or[k, default]` | the value, or `default` |
| `contains[k]`, `remove[k]` | tests for or removes a key |
| `iter[]` | an iterator with `next[]`, `key[]`, and `value[]` |
| `count[]`, `reserve[n]?`, `clear[]` | size and capacity |

```sigma run title="Counting occurrences"
use[std::io];
use[std::alloc::heap];
use[hashmap_i64 from std::collections::hashmap];

func main[] return[i64!_] {
    expr xs: array[i64, 6] = [3, 1, 3, 3, 1, 2];
    mut seen = hashmap_i64[i64][heap::default_allocator[]];
    defer seen.deinit[];
    over[i = 0 until xs.len] {
        seen.put[xs[i], seen.get_or[xs[i], 0] + 1]?;
    };

    mut most = 0;
    mut it = seen.iter[];
    limit[it.next[]] {
        if[it.value[] > most] { set most = it.value[]; };
    };
    io::print[seen.count[], " different, most frequent ", most, " times\n"];
    return Ok[0];
}
```

```text expect=0
3 different, most frequent 3 times
```

- The iteration order is not specified. The map must not be modified during iteration.
- A `str` key is stored as a view, and its text must outlive the map. A `stringmap` copies
  its keys.

## `std::collections::hashset`

`insert[k]?` yields `true` if the key was not present. `contains[k]` and `remove[k]` return
a `bool`.

```sigma run title="Removal of duplicates"
use[std::io];
use[std::alloc::heap];
use[hashset_str from std::collections::hashset];

func main[] return[i64!_] {
    expr words: array[str, 4] = ["a", "b", "a", "c"];
    mut seen = hashset_str[heap::default_allocator[]];
    defer seen.deinit[];
    over[i = 0 until words.len] {
        if[seen.insert[words[i]]?] { io::print[words[i], " "]; };
    };
    io::print["\n"];
    return Ok[0];
}
```

```text expect=0
a b c 
```

## `std::collections::tree`

A tree has the operations of a map and maintains its keys in order. `min_key[]`,
`max_key[]`, `next_key[k]`, `prev_key[k]`, and `ceil_key[k]`, the smallest key not less than
`k`, return an error if there is no such key.

```sigma run title="Ordered keys"
use[std::io];
use[std::alloc::heap];
use[tree_i64 from std::collections::tree];

func main[] return[i64!_] {
    mut t = tree_i64[str][heap::default_allocator[]];
    defer t.deinit[];
    t.put[30, "c"]?;
    t.put[10, "a"]?;
    t.put[20, "b"]?;
    io::print[t.min_key[]?, " ", t.next_key[10]?, " ", t.ceil_key[25]?, "\n"];
    return Ok[0];
}
```

```text expect=0
10 20 30
```

## Queues, stacks, and rings

A queue has the operations `push_back[v]?`, `push_front[v]?`, `pop_front[]`, `pop_back[]`,
`front[]`, `back[]`, and `get[i]`. A stack has `push[v]?`, `pop[]`, and `peek[]`.

```sigma run title="A queue"
use[std::io];
use[std::alloc::heap];
use[queue_new from std::collections::queue];

func main[] return[i64!_] {
    mut q = queue_new[i64][heap::default_allocator[]];
    defer q.deinit[];
    over[i = 1 to 3] { q.push_back[i * 100]?; };
    limit[!q.is_empty[]] { io::print[q.pop_front[], " "]; };
    io::print["\n"];
    return Ok[0];
}
```

```text expect=0
100 200 300 
```

A ring uses storage provided by the caller and does not allocate. `push` returns `false` if
the ring is full. `push_overwrite` replaces the oldest element.

> **Lowering.** A vector is an address, a length, and a capacity. A hash map is an
> open-addressing table with one control byte per slot. A tree is an AVL tree.
