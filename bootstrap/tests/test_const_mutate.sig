// Test: attempt to mutate a const variable via op set
// The compiler currently does not enforce const immutability,
// so this will likely succeed (demonstrating the missing check).
// expect-error: 1 error[S009]

use[std.io];

const[int][my_val] = 42;

declare func[main]() return[void] {
    eval println[my_val];
    op set[my_val] = 99;
    eval println[my_val];
}
