// Should fail: passing argc (int) to a function that expects str — E007
// expect-error: 1 error[S007]

use[std.io];

declare func[needs_str(s[str])] return[void] {
    op io.out[str][s];
}

declare func[main(argc[int])] return[void] {
    eval needs_str[argc];
}
