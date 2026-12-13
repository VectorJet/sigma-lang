# simd feature tests

`cases.txt` lists name patterns (globs) of the end-to-end cases in
`tests/integration/frontend/` that exercise `simd`. Run them with

    build/sigc run tools/compiler-tools/feature-test.sigs simd [compiler] [sigc test options]
