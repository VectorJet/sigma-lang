// Spec §10: typed parameters in function declarations
// expect-error: 1 error[P001]

use[std.io];

declare func[dot(vec[float][u], vec[float][v])] return[float] {
    0.0
}

declare func[main]() return[void] {
    halt;
}
