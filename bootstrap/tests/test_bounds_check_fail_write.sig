// expect-halt

use[std.io];

declare func[main()] return[void] {
    vec[byte][buf] size[5];
    op set[buf[5]] = 1; // Should fail bounds check (valid indices are 0 to 4)
}
