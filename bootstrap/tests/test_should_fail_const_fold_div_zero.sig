// Expected failure: division by a compile-time zero inside a const
// initializer fails the fold with error[E031]: division by zero in
// constant expression. The original AST is kept and compilation stops.
// expect-error: 1 error[P031]

use[std.io];

const[int][B] = 100 / 0;

declare func[main] {
    halt;
}
