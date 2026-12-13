// Positive test: compound bitwise update ops on vec-element targets with an
// int-typed element compile and run (10 | 5 = 15). Guards the int-vec path of
// the semantic compound-bitwise target check added for .ce_assign_need_int parity.
// expect-out-raw: 15

use[std.io];

declare func[main]() return[void] {
    vec[int][nums] size[4];
    op set[nums[0]] = 10;
    op set[nums[0]] |= 5;
    expr[r] = nums[0];
    op io.out[int][r];
}
