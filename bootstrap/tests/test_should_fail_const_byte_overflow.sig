// Expected failure: a const[byte] initialized with a value that overflows
// the byte range fails with error[E005]: const binding type mismatch.
// Here 1 << 8 folds to 256 at compile time, which does not fit in a byte.
// (Note: byte consts currently reject int-literal values entirely — even
// in-range ones like 44 — since there is no byte coercion path yet.)
// expect-error: 1 error[S005]

use[std.io];

const[byte][C] = 1 << 8;

declare func[main] {
    halt;
}
