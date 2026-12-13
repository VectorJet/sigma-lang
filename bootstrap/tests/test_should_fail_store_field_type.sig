// Negative test: assign str (\"hello\") to store field typed int | null
// The semantic checker should catch this: str is incompatible with int|null.
// expect-error: 1 error[S011]

use[std.io];

store[container] {
    int | null [val];
}

declare func[main]() return[void] {
    op set[container[val]] = "hello";
    op io.out[int][container[val]];
}
