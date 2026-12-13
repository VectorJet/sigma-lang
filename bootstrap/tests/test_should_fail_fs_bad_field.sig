// expect-error: 1 error[C029]

use[std.sys];

declare func[main]() return[void] {
    expr[x] = sys[invalid_field_name];
}
