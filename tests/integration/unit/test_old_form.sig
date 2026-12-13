// the pre-@test item form is an error that names the new spelling
// flags: --test
// expect-error: P001
// expect-diag: is now written `@test["name"] { }`
test "old" { test::eq[1, 1]; }
