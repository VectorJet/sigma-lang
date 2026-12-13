// expect-out-raw: 6566

use[std.io];

declare func[main()] return[void] {
    vec[byte][buf] size[4];
    op set[buf[0]] = 65;
    op set[buf[1]] = 66;
    eval print[buf[0]];
    eval print[buf[1]];
}
