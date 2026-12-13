// Test: qword[ptr] returns int — passing to str param should fail
// expect-error: 1 error[S007]

use[std.io];

store[point] {
    var[x];
    var[y];
}

declare func[needs_str(a[str])] {
    op io.out[str][a];
}

declare func[main]() return[void] {
    expr[p] = point[x = 42, y = 99];
    eval needs_str[qword[p]];
}
