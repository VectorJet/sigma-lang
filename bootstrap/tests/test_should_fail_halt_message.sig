// Spec §13: halt with diagnostic message
// expect-error: 1 error[P001]

use[std.io];

declare func[sqrt(x)] return[float] {
    pred[bool][x < 0] -> { halt["domain: sqrt requires x >= 0"]; };
    x
}

declare func[main]() return[void] {
    halt;
}
