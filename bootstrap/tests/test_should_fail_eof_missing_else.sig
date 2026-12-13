// expect-error: 1 error[P002]

use[std.io];

declare func[main]() return[void] {
    expr[x] = 1;
    if[x == 1] {
        op io.out[str]["yes\n"];
    } elif[x == 2] {
        op io.out[str]["maybe\n"];
}
