// test_warn_limit_unbounded.sig
// Verifies that a single-slot limit (no condition/step) emits W001 warning
// expect-halt

declare func[main]() {
    limit[3] {
        halt;
    }
}
