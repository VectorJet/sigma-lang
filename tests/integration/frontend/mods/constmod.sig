// Constants of another module, with initializers it computes itself. A
// constant has no storage, so an importer that takes its address (a variadic
// `any` argument array) has to materialize a copy (i64 and str both).
const STEP: i64 = 2;
export const START: i64 = STEP + 2;
export const DEPTH: i64 = START * 7 + 2;
export const URL: str = "https://x";
