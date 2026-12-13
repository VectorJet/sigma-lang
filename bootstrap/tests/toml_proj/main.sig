// main.sig - compiled from deep/nested/ inside the project, so neither the
// cwd-relative nor the importer-dir candidates can find src/lib.sig or the
// vendored std/. Only the SIGMA.toml root (root = "src") resolves them.
// The vendored std/io.sig under the project root proves std is just a
// directory here - no compiler special-casing.

use[std.io];
use[lib];

declare func[main()] return[void] {
    expr[r] = lib.double[21];
    op io.out[int][r];
    op io.out[str]["\n"];
}
