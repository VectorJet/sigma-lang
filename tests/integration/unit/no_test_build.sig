// Outside a test build the test items are not compiled at all: main runs.
// expect-out-raw: main\n
func main[] {
    io::print["main\n"];
}

@test["never compiled"] {
    test::eq[this_does_not_exist[], 1];
}
