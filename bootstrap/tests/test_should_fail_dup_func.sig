// Should fail: duplicate function names
// expect-error: 1 error[C023]

declare func[main] {
    expr[x] = 1;
}

declare func[main] {
    expr[y] = 2;
}
