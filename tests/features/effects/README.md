# effects feature tests

`cases.txt` names the end-to-end cases (in `tests/integration/frontend/`) that
exercise effect sets, capability imports (`use[... with ...]`) and handlers.
Run them with

    build/sigc run tools/compiler-tools/feature-test.sigs effects [compiler] [sigc test options]

which runs only these cases with the given compiler (default `build/sigc`).
