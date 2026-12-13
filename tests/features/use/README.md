# use feature tests

`cases.txt` names the end-to-end cases (in `tests/integration/frontend/`) that
exercise `use`: module paths, aliases, item lists, re-exports, import cycles,
mode rules and C header imports. Run them with

    build/sigc run tools/compiler-tools/feature-test.sigs use [compiler] [sigc test options]

which runs only these cases with the given compiler (default `build/sigc`).
