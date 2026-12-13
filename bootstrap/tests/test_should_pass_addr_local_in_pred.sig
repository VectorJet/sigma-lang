// Positive test: addr[local] used in pred arm body expr binding (not a return) is safe
// expect-out-raw: ok

use[std.io];

declare func[main] {
    expr[x] = 42;
    pred[bool][true] -> {
        expr[p] = addr[x];
        op io.out[str]["ok"];
    };
}
