// Test: dot access to a nonexistent global var of the imported std.fs store
// must fail with error[E029] — the base IS a store but no such variable
// exists (distinct from E028, which is an unknown/instance-less base).
// expect-error: 1 error[C029]

use[std.fs];

declare func[main]() return[void] {
    expr[x] = fs.invalid_field_name;
}
