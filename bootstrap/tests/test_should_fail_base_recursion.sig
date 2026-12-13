// Spec §10: base recursion termination
// expect-error: 1 error[P001]

use[std.io];

declare func[factorial(x)] return[int] {
    base[x -> 0] { 1 }
    factorial[x - 1] * x
} return

declare func[main]() return[void] {
    eval[println(factorial(5))];
}
