// Test: addr[param] in return statement (not implicit) inside base body should be rejected
// The return keyword with an addr[local] argument creates a dangling pointer
// just like an implicit return does. The semantic checker detects this via
// sem_check_addr_escape in the cs_return_stmt handler.
// expect-error: 1 error[S012]

use[std.io];

store[my] {
    mut int[x];
}

declare func[bad(param[int])] {
    base[x -> 0] {
        return addr[param];
    };
}

declare func[main] {
    eval bad[42];
}
