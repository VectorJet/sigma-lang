# match feature tests

`cases.txt` lists name patterns (globs) of the end-to-end cases in `tests/integration/frontend/` that exercise `match`. Run them with

    build/sigc run tools/compiler-tools/feature-test.sigs match [compiler] [sigc test options]
