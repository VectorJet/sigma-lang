// Spec §5, §16: built-in mathematical constants (pi, e, i, phi, gamma, tau)
// These should be available without any import
// expect-error: 1 error[C020]

use[std.io];

declare func[main]() return[void] {
    eval println[pi];
    eval println[e];
}
