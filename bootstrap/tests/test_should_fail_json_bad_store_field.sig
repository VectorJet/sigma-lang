// Should fail: accessing json[nonexistent] where 'nonexistent' is not a store field
// Expected error: error[E029]
// expect-error: 1 error[C029]

use[std.io];

store[json] {
    var[pos];
}

declare func[main]() return[void] {
    op set[json[nonexistent]] = 42;
    op io.out[int][json[nonexistent]];
}
