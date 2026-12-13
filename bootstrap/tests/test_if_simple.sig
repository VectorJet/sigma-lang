// Minimal if test
use[std.io];

declare func[main] {
    // Simple true branch
    if[1 == 1] {
        eval io.out[int][42];
    };
    
    // Simple false branch
    if[0 == 1] {
        eval io.out[int][99];
    };
}
