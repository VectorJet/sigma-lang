// Positive test: addr[vec_name] should compile fine (vec is statically allocated data)
// expect-out-raw: ok

use[std.io];

declare func[main] {
    vec[byte][buf] size[4];
    expr[p] = addr[buf];
    op io.out[str]["ok"];
}
