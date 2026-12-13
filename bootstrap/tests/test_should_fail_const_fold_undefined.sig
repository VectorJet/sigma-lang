// Expected failure: a const initializer referencing an undefined identifier
// fails the compile-time fold with error[E031]: undefined constant. The
// fold keeps the original AST (no crash, no bad codegen) and compilation
// stops with a clean parse error.
// expect-error: 1 error[P031]

use[std.io];

const[int][A] = UNDEFINED + 1;

declare func[main] {
    halt;
}
