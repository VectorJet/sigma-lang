# Editor support

Syntax support for Sigma (`.sig`, `.sigs`, `.sigma`). There is no language
server yet; formatting goes through `sig fmt -` (stdin to stdout).

## Finding the toolchain: `sig env --json`

Editor plugins should not guess where Sigma is installed. `sig env --json`
prints one object:

```json
{
  "version": "0.1",
  "exe": "/usr/local/bin/sig",
  "root": "/usr/local/lib/sigma/",
  "lib_dir": "/usr/local/lib/sigma/sigma/lib",
  "runtime": "/usr/local/lib/sigma/runtime/sigma_rt.sigil",
  "std_cache": "/usr/local/lib/sigma/.sigma-cache/std/",
  "cache": ".sigma-cache",
  "target": "arm64",
  "targets": "amd64 arm64 rv64 arm32"
}
```

`lib_dir` is the standard library: `std::io` lives at `<lib_dir>/std/io.sig`
(or `std/io/` for a directory package). The Vim ftplugin, the Neovim module
(`require('sigma').env()`) and `sigma-mode.el` (`sigma-env`,
`sigma-find-module`) use it to put std on the search path, so `gf` on a
module path works. `sig targets --json` lists the target architectures.

| Editor | Directory | Kind |
|---|---|---|
| VS Code | `vscode/` | TextMate grammar, snippets, brackets |
| JetBrains IDEs | `jetbrains/` | TextMate bundle (see its README) |
| Sublime Text | `sublime/` | `.sublime-syntax` |
| Vim / Neovim | `vim/` | regex syntax, ftdetect, ftplugin |
| Neovim (tree-sitter) | `neovim/` | nvim-treesitter registration |
| Helix | `helix/` | `languages.toml` entry |
| Zed | `zed/` | dev extension |
| Emacs | `emacs/` | `sigma-mode.el` |
| Kate / KDE | `kate/` | KSyntaxHighlighting XML |
| nano | `nano/` | `sigma.nanorc` |
| micro | `micro/` | `sigma.yaml` |
| Geany | `geany/` | custom filetype (C lexer) |
| (any) | `tree-sitter-sigma/` | grammar + queries |

The regex grammars all follow `vscode/syntaxes/sigma.tmLanguage.json`; when
the language gains a keyword or operator, change it there first, then mirror it
in the others (`jetbrains/` is that file in XML-plist form).

## Install

- **VS Code**: copy or symlink `vscode/` to `~/.vscode/extensions/sigma-lang`,
  or `npx @vscode/vsce package` inside it and install the `.vsix`.
- **Vim**: `set rtp+=/path/to/editors/vim` (or copy the three folders into
  `~/.vim`).
- **Neovim + nvim-treesitter**: put `editors/neovim` on the runtimepath and
  call `require('sigma').setup()`, then `:TSInstall sigma`.
- **Helix**: see the comments at the top of `helix/languages.toml`.
- **Zed**: "zed: install dev extension" and pick `editors/zed` (edit the
  grammar `repository` in `extension.toml` first). The query files there are
  symlinks into `tree-sitter-sigma/queries/`.
- **Emacs**: `(add-to-list 'load-path "/path/to/editors/emacs")` and
  `(require 'sigma-mode)`.
- **Sublime / Kate / nano / micro / Geany**: the header comment of each file says where it goes.

## tree-sitter-sigma

```sh
cd editors/tree-sitter-sigma
tree-sitter generate   # rewrites src/ from grammar.js
tree-sitter test       # test/corpus/*.txt
tree-sitter parse -q --stat $(git ls-files '../../*.sig')   # real-code check
```

The grammar is permissive on purpose (raw `@asm`/`@sigil`/`internc` bodies
are balanced token trees, patterns are expressions) so highlighting survives
half-typed code. About 94% of the repository's `.sig`/`.sigs` files (outside
`bootstrap/`, frozen code and negative tests) parse without an error node;
the rest are rare forms such as `grad[f wrt x]`, `return[T from a, b]`
contracts and `get_(field)` generated names.

Queries: `highlights`, `folds`, `indents`, `injections` (`@asm` as asm,
`internc` as C), `locals`, `tags`, `textobjects`.
