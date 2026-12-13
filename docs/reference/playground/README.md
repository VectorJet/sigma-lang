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
reference, and a terminal on a shell in the guest. Run types
`sig main.sig ... && ./main` into that shell; the shell stays usable, with
`sig` on `PATH`.

The page compiles in the browser with the real compiler. `play/sdk.tgz` holds
`build/sig`, `runtime/`, the std sources, and a std module cache warmed by
compiling every example. Cache keys include absolute paths and the
toolchain files' mtimes, so `site.mjs` stages the toolchain at
`/tmp/sigma-sdk` (where the guest unpacks it) and pins those mtimes to whole
seconds. A std module no example uses compiles on first use, which is slow
in the guest (tens of seconds).
