// expect-halt

use[std.io];

declare func[main()] return[void] {
    vec[int][buf] size[3];
    eval print[buf[3]]; // Should fail bounds check (valid indices are 0, 1, 2)
}
