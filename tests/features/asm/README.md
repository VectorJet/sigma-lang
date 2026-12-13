# asm feature tests

`cases.txt` lists name patterns (globs) of the end-to-end cases in `tests/integration/frontend/` that exercise `asm`. Run them with

    build/sigc run tools/compiler-tools/feature-test.sigs asm [compiler] [sigc test options]
