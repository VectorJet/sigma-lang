# controlflow feature tests

`cases.txt` lists name patterns (globs) of the end-to-end cases in `tests/integration/frontend/` that exercise `controlflow`. Run them with

    build/sigc run tools/compiler-tools/feature-test.sigs controlflow [compiler] [sigc test options]
