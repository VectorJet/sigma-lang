// Test: conditional branch on argc value
// When argc == 1 (no extra args): prints 99
// When argc > 1 (extra args passed): prints 0
use[std.io];

declare func[main(argc[int])] return[void] {
    if[argc == 1] {
        op io.out[int][99];
    } else {
        op io.out[int][0];
    };
}
