// Should fail: using json namespace without use[json] declaration
// Expected error: error[E017]
// expect-error: 1 error[C017]

declare func[main]() return[void] {
    op json.skip_ws[buf];
}
