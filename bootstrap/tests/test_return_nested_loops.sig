// Positive test: return inside nested loops exits all scopes
// Outer loop runs i=0..2, inner loop runs j=0..9 but always returns on j=0.
// If return only exited the inner loop, the outer loop would continue
// and the function would eventually return -1 from the fallthrough.
// Correct behavior: returns 0 immediately on first inner iteration.
// expect-out-raw: 0

use[std.io];

declare func[find_first()] return[int] {
    limit[i = 0][i < 3][i += 1] {
        limit[j = 0][j < 10][j += 1] {
            return j;
        };
    };
    return -1;
}

declare func[main]() return[void] {
    expr[y] = find_first[];
    op io.out[int][y];
}
