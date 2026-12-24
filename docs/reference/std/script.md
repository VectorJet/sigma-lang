# Scripts

A file with the extension `.sigs` is a script. Its statements are executed in order, without
a `main`, and `sig run` compiles and executes it in one step. `std::script` combines the
functions that scripts commonly require:

```text
#!/usr/bin/env -S sig run
caps[fs, proc, env];
use[std::io];
use[std::script];

script::run[["mkdir", "-p", "out"]]?;
expr files = script::glob["src/*.txt"]?;
mut at = 0;
limit[at < files.len as i64] {
    expr end = script::line_end[files[..], at];
    expr path = files[at until end] as str;
    script::run[["cp", path, "out/"]]?;
    set at = end + 1;
};
io::print["done\n"];
```

`caps[...]` declares the capabilities of the script: files, processes, and the environment.
Code that requires a capability that is not declared is rejected.

| Function | Semantics |
|---|---|
| `script::arg[i]`, `arg_count[]` | the arguments; the first has index 0 |
| `script::run[[...]]?` | executes a program that must succeed |
| `script::status[[...]]?`, `output[[...]]?` | returns the exit status or the output |
| `script::read[path]?`, `write[path, s]?`, `exists[path]` | file access |
| `script::glob[pattern]?`, `files[pattern]?` | matching paths, one per line; `files` searches all directories and applies `.gitignore` |
| `script::line_end[s, at]` | the end of the line that begins at `at` |
| `script::replace[s, from, to]?`, `sort_lines[s]?` | text operations |
| `script::temp_dir[prefix]?`, `remove_tree[path]?` | temporary directories |
| `script::load_json[d, path]?`, `load_toml[d, path]?` | parses a file into a [document](encoding.md) |

The module may also be used in ordinary programs:

```sigma run title="Iteration over lines"
use[std::io];
use[std::script];

func main[] return[i64!_] {
    expr s = script::sort_lines["pear\napple\nfig\n"]?;
    mut at = 0;
    limit[at < s.len as i64] {
        expr end = script::line_end[s[..], at];
        io::print["- ", s[at until end], "\n"];
        set at = end + 1;
    };
    return Ok[0];
}
```

```text expect=0
- apple
- fig
- pear
```
