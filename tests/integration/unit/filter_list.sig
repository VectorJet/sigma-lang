// --filter keeps the tests whose name contains the text; the rest count as
// filtered out.
// flags: --test
// args: --filter parse
// expect-out-raw: ok   parse empty\nok   parse one\ntest result: ok. 2 passed; 0 failed; 1 filtered out\n
@test["parse empty"] {
    test::eq[0, 0];
}
@test["format"] {
    test::eq[0, 1];
}
@test["parse one"] {
    test::eq[1, 1];
}
