# Modules and projects

Each source file is a module. A program consists of a root module and the modules it
imports.

## A second module

The file `words.sig` contains a word counter:

```sigma compile
// The number of words in s: runs of bytes that are not spaces.
func count[s: str] return[i64] {
    mut n = 0;
    mut inside = false;
    over[i = 0 until s.len] {
        expr space = is_space[s[i]];
        if[!space && !inside] { set n += 1; };
        set inside = !space;
    };
    return n;
}

private func is_space[c: u8] return[bool] {
    return c == b' ' || c == b'\n';
}
```

The file `main.sig` in the same directory imports it:

```text
use[std::io];
use[words];

func main[] {
    io::print[words::count["to be or not"], "\n"];
}
```

`sig run main.sig` compiles both modules. The program prints `4`.

- `use[words]` names the file without its extension. The module in `text/words.sig` is
  imported with `use[text::words]`.
- A declaration of another module is referred to as `module::name`.
- A declaration is visible to other modules unless it is marked `private`. A use of
  `words::is_space` in `main.sig` is C040.

## A folder of modules

A larger program often keeps its root module beside a folder of the same name:

```text
app.sig
app/components/header.sig
app/components/theme.sig
```

A module path is looked up from the folder of the importing file, then from the
project root (the folder holding `SIGMA.toml`), the working directory, the
installed library and each `-L` folder. So the root module imports the header by
its whole path:

```text
use[app::components::header];     // in app.sig
use[theme];                       // in header.sig: the file beside it
```

`use[components::header]` in `app.sig` would look for `components/header.sig`
beside `app.sig`, find nothing and stop with D039, which lists the files tried.

## Import forms

| Import | Reference |
|---|---|
| `use[words];` | `words::count[s]` |
| `use[words as w];` | `w::count[s]` |
| `use[count from words];` | `count[s]` |

The first form is preferred, since it shows the origin of each name.

## Projects

A directory that contains a `SIGMA.toml` is a project:

```text
[sigma]
mode = "classic"
```

The file `build.sig` describes the build. It is a Sigma program:

```sigma compile
use[std::build::plan];

func main[] {
    expr t = plan::target["count"];
    t.source["main.sig"];
    plan::emit[];
}
```

`sig build` compiles the modules that have changed. The executable is written to
`build/count` or to the path given by `t.output[...]`.

## Formatting and linting

`sig fmt` formats the files of the project. `sig nit` reports probable defects and
deviations from the style guide.

Reference: [Modules](../basics/modules.md),
[Projects and builds](../toolchain/build.md), [Style](../toolchain/style.md).
Next: [Tests and contracts](testing.md)
