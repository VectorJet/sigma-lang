// Spec §5, §10: tuple return types ((int, str))
// expect-error: 1 error[P001]

use[std.io];

declare func[divmod(a, b)] return[(int, int)] {
    (a / b, a % b)
}

declare func[main]() return[void] {
    halt;
}
