// Named field write on store with 3+ fields (color with r,g,b)
// Tests: write to first, middle, last field of a 3-field store
// expect-out-raw: 100200300

use[std.io];

store[color] {
    var[r];
    var[g];
    var[b];
}

declare func[main]() return[void] {
    expr[c] = color[r = 10, g = 20, b = 30];

    // Write to first field
    op set[c.r] = 100;
    // Write to middle field
    op set[c.g] = 200;
    // Write to last field
    op set[c.b] = 300;

    // Read all three back
    expr[vr] = c.r;
    op io.out[int][vr];
    expr[vg] = c.g;
    op io.out[int][vg];
    expr[vb] = c.b;
    op io.out[int][vb];
}
