// Test const keyword (spec §5)
// expect-halt

use[std.io];

const[int][my_val] = 42;

declare func[main] {
    op io.out[str]["const works\n"];
    halt;
}
