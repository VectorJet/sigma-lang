// test_warn_dcolon_deprecated.sig
// Verifies that the deprecated `::` alias of '.' (uniform dot access)
// emits warning[W004] once, while still resolving exactly like the dot
// form. Exits via halt; (non-zero) like the other warn fixtures.
// expect-halt

store[box] {
    public var[slot];
}

declare func[main]() {
    expr[p] = box::slot;   // :: is a deprecated dot alias -> W004
    halt;
}
