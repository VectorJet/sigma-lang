# Zork declarations

A module can declare its own diagnostic codes and the words Zork uses for
its types and functions. A compile-time `@zork` raise reports through the
same layout as a compiler report. A running program can write the same
report with `std::zork`.

## Declarations

`@zork` declarations stand among a module's items:

```text
zork-decl := "@zork" form "[" arguments "]" ";"
```

| Form | Arguments | Effect |
|---|---|---|
| `domain` | prefix, banner | codes with the prefix print `[Zork][banner]` |
| `code` | code, `error` or `warning`, title, book sections | declares a diagnostic code |
| `explain` | code, `why`, `fix`, `step`, `fact`, or `see`, text | adds a row to the code's card |
| `idiom` | pattern, why, fix | names another language's spelling and the Sigma form |
| `noun` | type, noun, gloss, optional plural | names a type in a sentence |
| `frame` | verb phrase, then `param = role` | describes a function's arguments |
| `deprecated` | message, book section | a call to the next function warns W042 |
| `misuse` | case, why, fix, try, book section | advice for a known misuse of the next function |

`domain`, `code`, `explain`, `idiom`, and `noun` describe the module.
`deprecated`, `misuse`, and `frame` attach to the function declared next.

```sigma compile
@zork domain["GFX", "Graphics"];
@zork code["GFX001", error, "Sprite is too large", "4.2"];
@zork explain["GFX001", why, "A sprite is at most 64 by 64 pixels."];
@zork explain["GFX001", fix, "Split the sprite into tiles."];
@zork code["GFX002", warning, "Sprite size is not a power of two", ""];

@zork deprecated["Use gfx::draw instead.", "4.3"];
export func blit[x: i64] return[i64] {
    return x;
}

export func draw[x: i64] return[i64] {
    return x;
}

export store Sprite {
    w: i64;
    h: i64;
}
@zork noun["Sprite", "sprite", "a bitmap the hardware draws"];

@zork frame["place a sprite", s = "the image to draw"];
export func place[s: Sprite, x: i64] return[i64] {
    return x;
}
```

A caller that passes a number to `place` gets a sentence built from the
frame, the nouns, and the argument types. No one writes that sentence by
hand.

## Raising a diagnostic

`@zork[severity, code, message]` reports at compile time. Named arguments
add rows: `why`, `fix`, `try`, `note`, and `book`.

```sigma run
use[std::io];

@zork domain["APP", "App"];
@zork code["APP001", warning, "Value is large", ""];

func main[] {
    @zork[warning, "APP001", "value is 12"];
    io::print["ok\n"];
}
```

```text expect=0
ok
```

The program compiles and runs. Zork writes the warning to standard error:

```text
[Zork][App] warning[APP001]: value is 12
 --> main.sig:7:10
   |
 7 |     @zork[warning, "APP001", "value is 12"];
   |          ^
```

An `error` severity stops the build. Inside a `@comptime` function the report
points at the call that started the evaluation, with a note that names the
raise.

## At run time

`std::zork` writes the same report from a running program. `zork::error` and
`zork::warning` make a `Report`. Its ops `at`, `banner`, `note`, `why`,
`fix`, `try_code`, and `book` fill the rows. `zork::report` writes it,
`zork::errors[]` and `zork::warnings[]` count reports, and `zork::finish[]`
is the exit status.

```sigma run
use[std::zork];
use[std::io];

func main[] return[i64] {
    mut r = zork::error["S009", "the binding cannot change"];
    r.at["main.sig", 4, 9];
    r.why["The binding was not declared mut."];
    r.fix["Declare it with mut."];
    r.book["8.6"];
    zork::report[r];
    io::print[zork::errors[], " ", zork::warnings[], "\n"];
    return zork::finish[];
}
```

```text expect=1
1 0
```

## Errors from user code

`onerror[e] { ... }` is an `errdefer` that sees the error. Its body runs when
an error leaves the function after the `onerror`, through `?` or an explicit
`return Err[...]`, with `e` bound read-only to the error value. The error then
continues to the caller unchanged.

- The body adds context; it does not handle the error. To recover, use
  `catch`.
- The body cannot `return`, use `?`, or `break` or `continue` out of itself
  (S105). `e` is read-only (S009).
- `onerror` needs a function that returns `T!E`. `e` has type `E` (S105).
- `onerror` runs on error exits only, newest first, together with the
  `errdefer`s and `defer`s of the function.
- Up to 8 rows are kept, each up to 152 bytes. The text is copied, so it may
  be built on the stack. A new `return Err[...]` starts afresh.

```sigma run title="Adding context on the error path"
use[std::io];
use[std::zork];

errset LoadError { Missing; Corrupt; }

func read_part[n: i64] return[i64!LoadError] {
    if[n == 2] { return Err[LoadError.Corrupt]; };
    return Ok[n * 10];
}

func load[path: str] return[i64!LoadError] {
    onerror[e] {
        zork::note[path];
    };
    expr a = read_part[1]?;
    expr b = read_part[2]?;
    return Ok[a + b];
}

func main[] {
    expr x = load["a.cfg"] catch[0];
    io::print[x, "\n"];
}
```

```text expect=0
0
```

`main` may return `T!E`. An `Ok[v]` is the exit status. An `Err[e]` that
leaves `main` is reported by `std::zork::boundary` and exits with status 1:

```sigma run title="main returning a result"
use[std::io];

errset AppError { Broken; }

func main[] return[i64!AppError] {
    io::print["before\n"];
    return Err[AppError.Broken];
}
```

```text expect=1
before
```

The report goes to standard error. `zork::from_error[e]` builds it directly
from an error value. Its message is `e.message[]` when `E` has that op, and
otherwise the variant name under its type name (`LoadError.Corrupt`). A plain
`errset` therefore needs no code of its own.

## Rules

- A code is capital letters, then digits. A malformed declaration is S103.
- The severity belongs to the code. A raise with another severity is S103.
- A raise of a code that no `@zork code[...]` declares is S104.
- The same code declared twice with one title is one code. Two titles are
  S104.
- A module interface (`.sigi`) carries the module's `@zork` declarations.
  Importers get the same codes, banners, and advice without recompiling the
  library.
- `#[zork misuse[...]]` is the older attribute spelling. It is still read.
- A call to a function marked `@zork deprecated[...]` is W042. The message
  is the fix.
- `@zork` is compile-time only. It adds no runtime dispatch. `std::zork`
  is the runtime half.

> **Lowering.** A declaration becomes data in the module's interface. A
> raise is a report during checking and emits no code. `std::zork` is a
> normal library; only a program that uses it pays for the report layout.
