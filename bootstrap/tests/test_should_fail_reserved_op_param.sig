// Should fail: reserved type keyword used as an operation parameter name.
// expect-error: 1 error[P036]

store[allocator] {
    declare op[free(ptr)] {
    };
}

declare func[main] return[void] {
}
