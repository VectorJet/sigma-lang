// {{name}}: a library
export func add[a: i64, b: i64] return[i64] {
    return a + b;
}

@test["add"] {
    test::eq[add[2, 3], 5];
}
