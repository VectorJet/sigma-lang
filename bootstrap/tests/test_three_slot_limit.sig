// expect-out-raw: For loop testing:\n0\n1\n2\n3\n4\nWhile loop testing:\n10\n9\n8\n7\n6\n

use[std.io];

declare func[main] {
    op io.out[str]["For loop testing:\n"];
    limit[i = 0][i < 5][i += 1] {
        op io.println[i];
    }

    op io.out[str]["While loop testing:\n"];
    expr[x] = 10;
    limit[][x > 5][x -= 1] {
        op io.println[x];
    }
}
