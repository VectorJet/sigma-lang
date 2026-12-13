// Positive test: addr[global] in a pred arm body is allowed
// Verifies that taking the address of a global inside a pred arm
// compiles and runs fine (no dangling-pointer error).
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main]() return[void] {
    pred[bool][true] -> {
        expr[p] = addr[global_x];
        op io.out[str]["ok"];
    };
}
