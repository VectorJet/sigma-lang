// expect-error: 1 error[C020]

use[std.io];

expr[g] = mystery_var;

declare func[main]() return[void] {
    eval io.out[int][g];
}
