// expect-out-raw: x=42\nbyte=A\nbool=1\n

use[std.io];

declare func[main]() return[void] {
    expr[x] = 42;
    expr[b] = 65;
    expr[flag] = 1;
    op io.println[str, "x=", int, x];
    op io.println[str, "byte=", byte, b];
    op io.println[str, "bool=", bool, flag];
}
