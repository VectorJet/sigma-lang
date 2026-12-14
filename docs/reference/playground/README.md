# Reference playground

The reference site runs its examples in the browser. Each runnable block is
compiled ahead of time to an aarch64 Linux binary, and Run executes it in
[unkernel](https://github.com/pithings/unkernel): a real Linux kernel compiled
to WebAssembly. Nothing runs on a server, so the site is published as static
files on GitHub Pages.

## Setup

    cd docs/reference/playground
    npm ci

`npm ci` gets the `unkernel` package. The page uses its base shell, so no
distro image is downloaded.

## Run locally

From the repository root, after `make`:

    node docs/reference/playground/server.mjs

Open <http://127.0.0.1:8787/>. The server builds the site with
`tools/reference/site.mjs --run` and serves it as static files.

Run needs a browser with WebAssembly JSPI: Chrome or Edge 137+, Firefox 153+,
Safari 27+.

## The playground page

`playground.html` has an editor, a list of every runnable example in the
reference, a standard-input field, and a terminal on an interactive shell in
the guest. Run compiles and executes the editor contents in a separate PTY,
leaving that shell usable for manual commands, with `sig` on `PATH`. Text in
the standard-input field is sent to the program and then closed (EOF); leave
it empty to type directly into the terminal. The field is saved locally and
included in new share links. Older source-only share links still work.

The page compiles in the browser with the real compiler. `play/sdk.tgz` holds
`build/sig`, `runtime/`, the std sources, and a std module cache warmed by
compiling every example. Cache keys include absolute paths and the
toolchain files' mtimes, so `site.mjs` stages the toolchain at
`/tmp/sigma-sdk` (where the guest unpacks it) and pins those mtimes to whole
seconds. On first visit, the browser downloads and extracts that archive,
then saves a versioned unkernel snapshot in IndexedDB. Later visits restore
the already-prepared Linux guest instead of downloading or extracting the
toolchain again. The snapshot is invalidated when either the toolchain or
unkernel build changes; clearing this site's browser storage also removes it.
A std module no example uses compiles on first use, which is slow in the
guest (tens of seconds).

Stop signals only the run PTY: SIGINT first, then SIGTERM and SIGKILL if
needed. The interactive shell stays alive even when a run has to be killed.
