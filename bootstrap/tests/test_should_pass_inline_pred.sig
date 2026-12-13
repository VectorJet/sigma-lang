// Test: inline unnamed predicate pred[type][expr] -> { body }
// expect-halt

declare func[main]() return[void] {
    expr[x] = 5;
    pred[bool][x > 0] -> {
        halt;
    };
}
