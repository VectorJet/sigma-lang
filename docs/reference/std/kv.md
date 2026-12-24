# Key-value store

`std::db::kv` stores text values by key in a single file. The complete contents are held in
memory while the store is open, so it is suited to small amounts of data.

```sigma run title="A persistent store"
use[std::io];
use[std::db::kv];
use[std::fs];

func main[] return[i64!_] {
    expr path = "/tmp/sigma-doc-state.db";
    fs::remove[path] catch[0];

    mut db = kv::open[path]?;
    db.put["user", "ada"]?;
    db.begin[];
    db.put["theme", "dark"]?;
    db.put["user", "grace"]?;
    db.commit[]?;
    db.close[];

    mut again = kv::open[path]?;
    io::print[again.count[], " ", again.get["user"], " ", again.has["color"], "\n"];
    again.close[];
    fs::remove[path]?;
    fs::remove["/tmp/sigma-doc-state.db.lock"] catch[0];
    return Ok[0];
}
```

```text expect=0
2 grace false
```

| Operation | Semantics |
|---|---|
| `get[k]` | the value, or `""`; `has[k]` tests for presence |
| `put[k, v]?`, `delete[k]?` | changes the store; the change is durable on return |
| `begin[]`, `commit[]?`, `rollback[]` | combines several changes into one atomic change |
| `compact[]?` | rewrites the file without obsolete values |

- After a crash, the store contains the last committed state.
- A store may be open in one process at a time. A second `open` returns `Locked`.
- A value returned by `get` is a view that is valid until the key is changed.
- `kv::open_sealed[path, password, kv::default_kdf[]]?` opens an encrypted store. An
  incorrect password is `BadKey`.
