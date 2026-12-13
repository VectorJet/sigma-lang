// Expected failure: compound bitwise operators are update operators (limit
// loop step slots), not expression operators. `1 <<= 4` inside an expression
// must be rejected with error[E001].
// expect-error: 1 error[P001]

use[std.io];

declare func[main] {
    expr[k] = 1 <<= 4;
    halt;
}
