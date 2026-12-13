use[std.io];

store[my_store] {
    mut int[x];
}

declare func[main] {
    op set[my_store[x]] = "hello";
}
