// test_should_pass_field_assign_compound.sig — compound update operators on
// dot-notation named-field targets (op set[p.x] += 1) in store-instance
// context (typed function params) and on chained member targets.
//
// Each compound op set reads the current field value, applies the update,
// and writes back (read-modify-write on the instance field):
//
//   bump:  q.x += 5  (10 -> 15)     q.y |= 8   (2  -> 10)
//   shift: r.x <<= 2 (15 -> 60)     r.y >>= 1  (10 -> 5)
//   clear: s.x &= ~1 (15 -> 14) then ^= 3 (14 -> 13); s.y untouched (0)
//   dec:   t.x -= 40 (100 -> 60)
//   chain: o.inner.x += 1 (7 -> 8)
//
// Expected output: "15,10,60,5,13,0,60,8"
// expect-out-raw: 15,10,60,5,13,0,60,8

use[std.io];

store[point] {
    var[x];
    var[y];
}

store[inner] {
    var[x];
}

store[outer] {
    var[inner];
    var[z];
}

declare func[bump(q[point])] {
    op set[q.x] += 5;
    op set[q.y] |= 8;
}

declare func[shift(q[point])] {
    op set[q.x] <<= 2;
    op set[q.y] >>= 1;
}

declare func[clear(q[point])] {
    op set[q.x] &= ~1;
    op set[q.x] ^= 3;
}

declare func[dec(q[point])] {
    op set[q.x] -= 40;
}

declare func[main] {
    expr[p] = point[x = 10, y = 2];
    eval bump[p];
    eval io.out[int][qword[p]];
    eval io.out[str][","];
    eval io.out[int][qword[p + 8]];
    eval io.out[str][","];

    expr[r] = point[x = 15, y = 10];
    eval shift[r];
    eval io.out[int][qword[r]];
    eval io.out[str][","];
    eval io.out[int][qword[r + 8]];
    eval io.out[str][","];

    expr[s] = point[x = 15, y = 0];
    eval clear[s];
    eval io.out[int][qword[s]];
    eval io.out[str][","];
    eval io.out[int][qword[s + 8]];
    eval io.out[str][","];

    expr[t] = point[x = 100, y = 0];
    eval dec[t];
    eval io.out[int][qword[t]];
    eval io.out[str][","];

    // chained dot compound: outer.inner.x += 1
    expr[inn] = inner[x = 7];
    expr[o] = outer[inner = inn, z = 99];
    op set[o.inner.x] += 1;
    expr[c] = o.inner.x;   // read the chained field back (7 + 1 = 8)
    eval io.out[int][c];
}
