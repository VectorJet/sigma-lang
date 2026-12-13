// expect-error: 1 error[P001]

use[std.io];

const[int][ANSWER] 42;

declare func[main]() return[void] {
    op io.out[str]["hi\n"];
}
