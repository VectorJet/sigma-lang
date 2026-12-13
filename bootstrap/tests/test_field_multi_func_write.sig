// Test: pass store instance to multiple functions, each writes different fields,
// then verify all fields in main.
// expect-out-raw: 102030401112030401112223040111222333401112223334447778889991115588866111

use[std.io];

store[record] {
    var[a];
    var[b];
    var[c];
    var[d];
}

// 4 functions: each writes exactly one different field
declare func[set_a(p[record], val)] return[void] {
    op set[p.a] = val;
}

declare func[set_b(p[record], val)] return[void] {
    op set[p.b] = val;
}

declare func[set_c(p[record], val)] return[void] {
    op set[p.c] = val;
}

declare func[set_d(p[record], val)] return[void] {
    op set[p.d] = val;
}

// Dump all 4 fields in order
declare func[dump(p[record])] return[void] {
    expr[va] = p.a;
    expr[vb] = p.b;
    expr[vc] = p.c;
    expr[vd] = p.d;
    op io.out[int][va];
    op io.out[int][vb];
    op io.out[int][vc];
    op io.out[int][vd];
}

// Write all 4 fields at once
declare func[set_all(p[record], va, vb, vc, vd)] return[void] {
    op set[p.a] = va;
    op set[p.b] = vb;
    op set[p.c] = vc;
    op set[p.d] = vd;
}

declare func[main]() return[void] {
    // Initialize record
    expr[p] = record[a = 10, b = 20, c = 30, d = 40];
    eval dump[p];           // "10203040"

    // Write to field a only via function, verify all fields
    eval set_a[p, 111];
    eval dump[p];           // "111203040"

    // Write to field b only, verify all fields
    eval set_b[p, 222];
    eval dump[p];           // "1112223040"

    // Write to field c only, verify all fields
    eval set_c[p, 333];
    eval dump[p];           // "11122233340"

    // Write to field d only, verify all fields
    eval set_d[p, 444];
    eval dump[p];           // "111222333444"

    // Write all 4 fields at once via single function
    eval set_all[p, 777, 888, 999, 111];
    eval dump[p];           // "777888999111"

    // Overwrite two fields, verify others unchanged
    eval set_a[p, 55];
    eval set_c[p, 66];
    eval dump[p];           // "5566888999111"
}
