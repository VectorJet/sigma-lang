# Terminal

`term` is a library, distributed alongside `std`, for styled output and full-screen terminal
programs.

```sigma run title="Styled output"
use[std::io];
use[term::style];
use[term::color];
use[term::text];

func main[] {
    expr warn = style::new[].bold[].fg[color::basic[3]];
    style::out[warn, "warning"];
    io::print[": disk almost full\n"];
    io::print[text::width["héllo 日本"], " columns\n"];
}
```

```text expect=0
warning: disk almost full
10 columns
```

`style::out` writes control sequences only if the output is a terminal that supports them. The
environment variables `NO_COLOR` and `FORCE_COLOR` override the detection. The output of the
example was not written to a terminal and is therefore unstyled.

| Purpose | Module |
|---|---|
| colors and text attributes | `term::style`, `term::color` |
| width of text in columns, wrapping, truncation | `term::text` |
| tables | `term::texttable` |
| rendering of Markdown, source code, and diffs | `term::markdown`, `term::code`, `term::diff` |
| full-screen programs with widgets | `term::ui` |
| full-screen programs in the model-update-view structure | `term::program` |
| cell-level drawing | `term::screen`, `term::render`, `term::session` |
| keyboard and mouse input | `term::input`, `term::keymap`, `term::mouse` |
| animation | `term::anim` |

The directory [examples/term](../../../examples/term/tui_demo.sig) contains complete programs:
`tui_demo.sig` uses the widgets, and `tea_demo.sig` the model-update-view structure. The
[README of the library](../../../sigma/lib/term/README.md) describes every module.
