// Should fail: bare else without preceding if
// expect-error: 1 error[P001]

use[std.io];

declare func[main] {
    else {
        eval io.out[int][42];
    };
}
