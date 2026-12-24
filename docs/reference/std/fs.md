# File system

`std::fs` operates on files, directories, and paths. Operations that access the file system
return an `IOError` on failure, such as `NotFound` or `PermissionDenied`.

## Complete files

| Function | Semantics |
|---|---|
| `file::load[path]?` | returns the contents as an `own str` |
| `file::save[path, text]?` | creates or replaces the file |
| `file::append_to[path, text]?` | appends to the file |
| `file::copy[from, to]?` | copies the file |
| `fs::remove[path]?` | removes the file |

```sigma run title="Writing and reading a file"
use[std::io];
use[std::fs];
use[std::fs::file];
use[std::collections::text];

func main[] return[i64!_] {
    expr path = "/tmp/sigma-doc-notes.txt";
    file::save[path, "one\n"]?;
    file::append_to[path, "two\n"]?;

    expr all = file::load[path]?;
    io::print[all[..]];
    text::free[all];

    fs::remove[path]?;
    match file::load[path] {
        Ok[s] => { text::free[s]; },
        Err[e] => { io::print["now: ", @tagName[e], "\n"]; },
    };
    return Ok[0];
}
```

```text expect=0
one
two
now: NotFound
```

## Open files

A `File` denotes an open file. It permits partial reads and writes.

| Purpose | Function |
|---|---|
| open an existing file for reading | `file::open_file[path, fs::O_RDONLY]?` |
| create or truncate a file | `file::create_file[path]?` |
| create a file that must not exist | `file::create_new_file[path]?` |
| other combinations | `file::open_file_with[path, options]?` |

The operations of a `File` are `read[buf]?`, `write[bytes]?`, `write_all[text]?`,
`read_all[]?`, `seek[offset, whence]?`, `len[]?`, `set_len[n]?`, `sync[]?`,
`lock_exclusive[]?`, and `close[]`. `close[]` takes ownership, and the file cannot be used
afterwards.

`read` returns the number of bytes read, which may be less than the size of the buffer. The
result 0 denotes the end of the file.

```sigma run title="Open options"
use[std::io];
use[std::fs];
use[std::fs::file];

func main[] return[i64!_] {
    expr path = "/tmp/sigma-doc-log.txt";
    mut o = file::open_options[];
    o.append[true];
    o.create[true];
    mut f = file::open_file_with[path, o]?;
    f.write_all["started\n"]?;
    f.close[];

    mut g = file::open_file[path, fs::O_RDONLY]?;
    mut buf: array[u8, 5];
    expr n = g.read[buf[..]]?;
    io::print[n, " bytes: ", buf[0 until n] as str, ", length ", g.len[]?, "\n"];
    g.close[];
    fs::remove[path]?;
    return Ok[0];
}
```

```text expect=0
5 bytes: start, length 8
```

Reading by lines uses a `buf_reader`; see [Input and output](io.md#buffering).

## Directories

| Function | Semantics |
|---|---|
| `dir::create_dir_all[path]?` | creates the directory and its parents |
| `dir::remove_dir_all[path]?` | removes the directory and its contents |
| `dir::list[path]?` | returns the names, one per line, as an `own str` |
| `dir::open_stream[path]?` | iterates over the entries |
| `dir::current_dir[]?`, `dir::set_current_dir[path]?` | reads or sets the working directory |

```sigma run title="Listing a directory"
use[std::io];
use[std::fs::dir];
use[std::fs::file];

func main[] return[i64!_] {
    dir::create_dir_all["/tmp/sigma-doc-dir/sub"]?;
    file::save["/tmp/sigma-doc-dir/a.txt", "x"]?;

    mut files = 0;
    mut folders = 0;
    mut d = dir::open_stream["/tmp/sigma-doc-dir"]?;
    limit[d.next[]] {
        if[d.is_dot[]] { continue; };
        match d.kind[] {
            4 => { set folders += 1; },
            _ => { set files += 1; },
        };
    };
    d.close[];
    io::print[files, " file, ", folders, " folder\n"];
    dir::remove_dir_all["/tmp/sigma-doc-dir"]?;
    return Ok[0];
}
```

```text expect=0
1 file, 1 folder
```

`kind[]` is 4 for a directory, 8 for a regular file, and 10 for a symbolic link.

## Metadata and links

| Function | Semantics |
|---|---|
| `stat::exists[path]`, `is_file`, `is_dir` | tests the path |
| `stat::metadata[path]?` | returns a store with `len`, `permissions`, `modified_secs`, and further fields |
| `stat::set_permissions[path, bits]?` | sets the permission bits |
| `link::rename[from, to]?` | renames a file |
| `link::symlink[target, path]?` | creates a symbolic link |
| `link::canonicalize[path]?` | returns the absolute path with links resolved |

## Paths

`std::fs::path` operates on the text of a path and does not access the file system:

```sigma run title="Components of a path"
use[std::io];
use[std::fs::path];

func main[] {
    expr p = "/home/ada/notes.tar.gz";
    io::print[path::dirname[p], " ", path::basename[p], " "];
    io::print[path::stem[p], " ", path::extension[p], "\n"];
}
```

```text expect=0
/home/ada notes.tar.gz notes.tar gz
```

`path::join[a, b]?` and `path::normalize[p]?` allocate and return an `own str`.

## Pattern search

`ignore::glob[root, "*.sig", ignore::DEFAULT]?` in `std::fs::ignore` returns the matching
paths under `root`, one per line. The rules of `.gitignore` files are applied.
