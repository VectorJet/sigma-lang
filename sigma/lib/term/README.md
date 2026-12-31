# term — terminal color, formatting and TUIs

A library beside `std` (`use[term::style]`), in layers; each uses only the ones above it.

| Module | What it is |
|---|---|
| `color` | Colors (16 / xterm 256 / RGB), downsampling, and case-insensitive ANSI names / `#RGB` / `#RRGGBB` parsing (after owo-colors and Chalk). |
| `style` | Styled text for command-line output: chainable foreground/background colors, bright colors, modifiers, overline, single/double/curly/dotted/dashed underline, independent underline color and visible-only output (after owo-colors, Chalk and colored). |
| `color_policy` | Per-stream `Auto` / `Always` / `AlwaysAnsi` / `Never` color decisions. Auto considers `CLICOLOR_FORCE`, `NO_COLOR`, `CLICOLOR`, `FORCE_COLOR`, `TERM`, `COLORTERM` and whether the stream is a TTY (after anstyle, colored and termcolor). |
| `text` | Text measured in terminal columns by grapheme cluster (UAX #29, checked against Unicode's GraphemeBreakTest): width, strip, pad, truncate, wrap. Handles 7-bit ESC and UTF-8 C1 control strings, emoji/text presentation, flags, modifiers, Indic conjuncts, spacing marks and Hangul. `width_table.sig` and `grapheme_table.sig` are generated (`tools/term/gen_width.sigs`, `gen_grapheme.sigs`, Unicode 17). |
| `input` | Terminal input bytes as key, mouse, paste, focus and reply events: a port of opentui's native input parser, checked against it (`tests/harness/term.sig`, input vectors). |
| `screen` | A cell buffer to draw into: colors with alpha, wide characters and grapheme clusters, hyperlinks, images (half blocks), scissor and opacity stacks, text, boxes (opentui's buffer core). |
| `render` | Writes what changed between two buffers: runs, synchronized output, cursor, OSC 8 hyperlinks, images with the Kitty graphics protocol (cropped to what shows) or as sixels (opentui's frame encoder). |
| `session` | Terminal input and optional full-screen ownership: raw mode, keyboard / mouse / paste / focus events, resize via SIGWINCH and terminal restoration. Full-screen sessions use the alternate screen and probe sync output, Kitty keyboard / graphics, sixel and cell size; `INLINE` sessions keep scrollback and skip those probes. It also collects validated OSC 52 clipboard replies after a read request. `poll_with[fd, timeout]` waits on the terminal and one other descriptor together (keys stay live while a program waits on a socket or a pipe); `OUTPUT` keeps output processing on for programs that print lines while reading keys; `INLINE | KITTY` asks for the Kitty keyboard protocol alone (once per process) and pushes disambiguate mode when the terminal has it; Ctrl+J's line feed is flagged `FLAG_KEY_LINEFEED`. |
| `layout` | Boxes in cells: rows and columns, fit / grow / fixed / percent, padding, gaps, borders (all sides or some, with custom characters), alignment, wrapping text, clipping, scrolling, and floating elements placed over the rest (after Clay). |
| `ui` | Immediate-mode TUIs: an app loop, keyboard focus, pointer capture and semantic mouse dispatch, and widgets (label, link, button, checkbox, text field, text area, chat prompt (Enter submits), placeholders, list, table, tabs, image, progress bar, spinner, scroll area). Can attach a `program` model; session key/mouse/paste/focus/resize events and frame ticks become messages, commands run inline (`program::background` ones on their own threads), `watch[fd]` and a thread-safe `mailbox[]` wake the loop on other input, and the model view paints after immediate-mode widgets. |
| `program` | Elm / Bubble Tea-style model → update → view core, typed key/mouse/resize/tick/focus/paste/quit messages, a bounded queue and explicit effect commands. `ui::app.attach_program` connects it to the terminal event/render loop; commands run inline by default, while standalone hosts can schedule effects and feed results through `send`. |
| `editor` | Reusable `EditBuffer` and `EditorView`: grapheme-safe cursor movement and deletion, range replacement, selections, home/end and vertical goal columns, bounded undo/redo snapshots, tabs, line numbers and viewport drawing; word, token and paragraph boundaries (fx's composer) and a one-slot kill buffer (`kill`, `yank`). |
| `hold` | Holds a program's own output (descriptors 1 and 2, in a memory file) while a full-screen view owns the terminal, and writes it out in order afterwards: a stream that keeps arriving never lands on the view. |
| `clipboard` | Replaceable `Clipboard` backend interface and OSC 52 adapter. Writes are Base64 encoded; reads are explicit requests and become available through the session only when the terminal replies. OSC 52 is capped at 3000 UTF-8 bytes to fit the input parser's bounded control-string buffer. |
| `event` | Generic target/listener dispatcher with capture, target and bubble phases, listener priorities, `stop_propagation`, `stop_immediate` and `prevent_default`. Targets use app-owned integer IDs; opaque event payloads carry domain-specific data. |
| `mouse` | Layout-aware pointer hit testing against ancestor content boxes, hover transitions, pointer capture, drag-local coordinates/deltas, click/double/triple click tracking, drag-end/drop and wheel events. It consumes decoded `input` mouse records and dispatches `MouseEvent` payloads through `event` capture/target/bubble listeners. In `ui::app`, register stable ids with `add_mouse_target[id, parent]` and listeners with `on_mouse[target, kind, capture, priority, context, handler]`; callbacks receive a borrowed `MouseEvent` through `event::Event.payload`. |
| `scroll` | One- and two-axis scroll models, clamped offsets, page/home/end, reveal-into-view, proportional draggable thumbs, scrollbar painting and deterministic inertial ticks. |
| `keymap` | Layered/contextual command bindings with modifiers, priorities, up-to-four-key chords, prefix timeouts, deferred commands and key replay after a mismatch or timeout. Dispatch returns app-owned command IDs; consume its single replay slot immediately after executing a deferred command. |
| `richtext` | Rich-text node trees for paragraphs, strong/emphasis/code/link and text leaves; inherited styles, hyperlinks, grapheme-aware wrapping/painting and UTF-8 byte-range selection snapped to grapheme boundaries. |
| `widgets` | Ratatui-inspired gauges (eighth-cell precision), line gauges, vertical / horizontal bar charts, multi-row sparklines, Cartesian line / scatter plots, and Canvas point / line / rectangle / circle primitives. All paint directly into `screen::buffer`. |
| `styled_buffer` | Growable styled output buffer implementing the writer interface; append plain or styled text, merge independent worker buffers, and flush to any writer (after termcolor and anstream). |
| `texttable` | Text tables drawn into a buffer: cells wrap (none / char / word, `text::break_line`), columns fit their content or the full width and shrink with a proportional (sqrt water fill) or balanced fitter, per-column alignment, padding, gaps, inner / outer borders in any `BORDER_*` style, a header row and a selected row (after opentui's TextTable). |
| `highlight` | Syntax highlighting without tree-sitter: byte-range `Spans` tagged with groups (keyword, string, comment, ...), a `Theme` of colors and attributes per group, and a table-driven lexer that keeps some context (definitions after `func` / `fn` / `def`, types after `store` / `struct` / `class` and after `:` in annotations, bound names, properties and methods after `.`, nested block comments, `${...}` interpolations lexed as code) with presets (`lang_for["sig" / "c" / "ts" / "rs" / "zig" / "go" / "py" / "sh" / "json" / "toml"]`). Any span source (a language server, another lexer) feeds the same views. |
| `gutter` | A line-number gutter: number overrides and offsets, hidden numbers, per-line and per-gutter backgrounds, signs, fixed or minimum digits, and diagnostics (severity, byte range, message) shown as gutter signs (after opentui's LineNumberRenderable). |
| `code` | A code view (after opentui's CodeRenderable): owned text, highlighting, a `gutter`, wrap modes, tabs, scrolling, cursor line, byte selection, diagnostics underlined in their severity's color with the message after the line, and `append` for streamed text. |
| `diff` | Unified diffs drawn unified or split (after opentui's DiffRenderable): file and hunk headers, old / new numbers, signs, added / removed colors for text and gutter, highlighting, removed / added lines paired in the split view with filler rows, the changed words inside paired lines marked (token LCS; rewritten lines are left whole), synced scrolling, hunk navigation. |
| `markdown` | Markdown with streaming (after opentui's MarkdownRenderable): headings, paragraphs, fenced code (highlighted), quotes, bullet / ordered / task lists, rules, pipe tables (via `texttable`), with quotes and list items as containers nesting any block to any depth; strong, emphasis, strike, code, OSC 8 links; concealed or dimmed markers. While streaming, a last line that could still become a table row, fence or setext underline waits, and open inline spans in the last block draw as closed; after `finish[]` it draws as the whole text would. Appends re-parse only from the last settled top-level block, and block heights are cached per width, so only visible blocks are drawn. |
| `heapbuf` | The growable heap blocks the views above keep their records in: none of them has a fixed capacity. |
| `anim` | A generic animation engine (after opentui's Timeline): f64 channels, timelines that tween them with 20 easing curves, loops with delays, alternation, one-off tweens, call events, synced child timelines, looping or open-ended timelines, and an event queue the app drains. Time is the app's frame delta, so tests are deterministic. |
| `views` | `markdown`, `code`, `diff`, `richtext` and `texttable` as elements of `ui`, sized by their style and scrolled by wheel and keys; `ui.app.custom` is the element they are built on (a measure and a paint callback). |
| `composer` | A chat prompt editor in `ui` over `editor`: soft wrap, height that follows the text, selection, undo, word movement, kill and yank, paste and click to place the cursor. |
| `vlist` | A virtualized scrolling list in `ui` for transcripts: items of any height, only those near the view are declared, it follows the end while you are there and holds the top item in place otherwise, with jump and a scrollbar. |
| `dsl` | High-level declarative TUI API over `ui`: typed builders for boxes, columns, rows, labels, buttons, toggles, selects, inputs, scroll boxes, split panes, modals, toasts and status bars. Named state (`label`, `input_text`, `select_index`, ...), human-readable key bindings parsed on top of `keymap` (`ctrl+s`, `alt+enter`, `g g`), responsive width / height breakpoints and draggable split panes. |
| `test_host` | Headless virtual-terminal host for tests: renders frames into an in-memory `screen::buffer`, injects synthetic key / text / mouse / resize events, exposes text and cell snapshots, and offers the `ui_host` effect for `handle/with` programs. |

## Composing the new primitives

The models stay independent of `ui.app`: an application owns its command execution and decides which input events update its editor, mouse state or scroll axes. This keeps the same editor/keymap/event APIs usable by a full-screen TUI, a prompt, a log viewer or an embedded terminal widget.

```sig
use[term::editor];
use[term::keymap];
use[term::clipboard];

mut document = editor::buffer_new[65536, 64];
expr edit = addr[document];
edit.insert["hello\nworld"];
edit.move_left[true];              // extend the selection by one grapheme
edit.undo[];

mut commands = keymap::keymap_new[64];
expr keys = addr[commands];
mut codes: array[i64, 1] = [115];   // 's'
mut mods: array[i64, 1] = [4];     // Ctrl
keys.bind[1, 0, 10, codes[..], mods[..], 1, 0];
// keymap::dispatch[...] returns command ID 1; the app performs the save.
```


Data widgets paint directly into a cell buffer, so they compose with layouts, clipping, and the normal diff renderer:

```sig
use[term::widgets];
use[term::screen];

mut screen = screen::buffer_new[48, 12];
expr dst = addr[screen];
mut samples: array[i64, 8] = [2, 7, 4, 9, 6, 10, 8, 12];
widgets::gauge[dst, 1, 1, 30, 1, 73, 100, screen::rgb[80, 220, 150], screen::rgb[32, 40, 48], "73%"];
widgets::sparkline[dst, 1, 3, 8, 5, samples[..], 12, widgets::LEFT_TO_RIGHT, screen::rgb[100, 180, 255], screen::TRANSPARENT];
widgets::bar_chart_horizontal[dst, 12, 3, 18, 5, samples[..], 12, screen::default_fg[], screen::TRANSPARENT];
```

For a Bubble Tea-style app, `program::new` takes an application-owned model address and `init`, `update`, and `view` callbacks. `step[]` consumes one message and returns the command (if any); the host executes it and sends its result back. To connect it to the built-in UI loop, call `app.attach_program[addr[model]]` before the first `app.frame[]`. The app translates session key, mouse, paste, focus and resize events into messages, emits a tick each frame, drains commands inline, and paints the model view after the immediate-mode widget tree. `app.quit[]` delivers `MSG_QUIT` before the final frame. Detach before freeing the program; the model and callback contexts remain caller-owned. Session paste/focus text is borrowed and is drained before the next terminal poll. `styled_buffer::new` gives each output task an independent styled writer buffer, which can be merged before a single terminal write.

For a clipboard session, construct `clipboard::osc52[addr[session]]`, call `copy[text]` or `request_paste[]`, then poll the session and check `session.clipboard_has_text[]` before reading `session.clipboard_text[]`. A terminal can refuse an OSC 52 request, so paste is intentionally asynchronous and never treated as guaranteed.

## Declarative TUI API and headless tests

`term::dsl` removes the `addr[...]` plumbing, integer target IDs and opaque payload casts of the low-level widgets. State is addressed by name, key bindings are written as strings, and the same view code runs in a real session or in a headless test host:

```sig
use[term::dsl];
use[term::keymap];
use[term::input];
use[term::layout];
use[term::session];
use[term::test_host];

mut keys = dsl::keys_new[16];
expr kb = addr[keys];
kb.bind["ctrl+s", 1];               // command ID 1
kb.bind["g g", 2];                  // chord of two keys

mut view = dsl::new[session::MOUSE];
expr vp = addr[view];
limit[vp.frame[100]] {
    if[vp.poll_keys[kb, 0, vp.millis[]] == 1] { vp.toast["Saved"]; };
    vp.box["root", layout::style[].column[].grow[]];
    vp.select["pick", TASKS[..], 0];
    vp.input["name", 16];
    vp.split_pane["split", false, layout::style[].grow[1]];
    vp.split_pane_a["split", layout::style[].grow[]]; vp.close[];
    vp.split_pane_divider["split"];
    vp.split_pane_b["split", layout::style[].grow[]]; vp.close[];
    vp.toast_bar[layout::style[]];
    vp.status_bar["app", "Tab focus · q quit"];
    vp.close[];
};

// headless: drive frames by hand and inspect cells
mut h = test_host::host_new[40, 10];
expr hp = addr[h];
hp.frame[]; draw[hp];                // draw calls view builders + hp.present[]
hp.key[input::KEY_TAB, 0]; hp.frame[]; draw[hp];
io::print[hp.snapshot[]];            // trailing-space-trimmed text rows
io::print[hp.cells[]];               // non-blank cells with fg/bg/attr
```

`tests/term/headless_snapshot.sig` is compared with `harness::golden` in `tests/harness/term.sig`; run the harness with `--bless` to update `tests/term/headless_snapshot.out`. `examples/term/dsl_demo.sig` is a full interactive app using the same API.

`std::io::terminal` adds `guard_new[]`, a linear store whose `enter[in, out, sync_on]` enters raw mode, optionally the alternate screen and synchronized output (`CSI ?2026h`), and whose `leave[]` restores everything; `sync_begin` / `sync_end` are also available for manual frame writes. `read_key` covers CSI / SS3 arrows, F1-F12, Insert, Home, End, Page Up / Page Down and modifier parameters.

`examples/term/term_views.sig` shows markdown streaming in, a code view with diagnostics, a diff (s: split) and a table, with pages sliding in by `anim`. `examples/term/term_demo.sig` shows the command-line layers, `examples/term/tui_demo.sig` a full immediate-mode TUI, `examples/term/tui_showcase.sig` grapheme clusters, tables, a text area, an animated image, links and terminal capabilities, and `examples/term/tea_demo.sig` attaches an Elm / Bubble Tea-style model to the UI event and render loop. The integration tests for the new primitives live in `tests/integration/term/*_test.sig`.

OpenTUI-derived input, cell-buffer, rendering, image and animation primitives are already native to `term`; these additions bring in Ratatui-style data widgets, Bubble Tea's model/update/view architecture, and the color / writer ergonomics from Chalk, owo-colors, colored, anstyle and termcolor. Video/audio playback and 3D rendering are not included: they need media and GPU backends rather than another terminal-cell widget. Tree-sitter is not used: highlighting comes from `highlight`'s lexers or from spans an app supplies.
