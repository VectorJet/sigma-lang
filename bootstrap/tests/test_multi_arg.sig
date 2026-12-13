use[std.io];

declare func[echo(a, b)] {
    op io.out[str]["echo called\n"];
}

declare func[main] {
    op io.out[str]["Hello, World!\n"];
}
