// Edge case: if with const values in conditions
// expect-out-raw: 102030405060708090

use[std.io];

const[int][a] = 1;
const[int][b] = 0;
const[int][c] = 42;

declare func[main] {
    // if[const == literal]
    if[a == 1] {
        eval io.out[int][10];
    };
    
    // if[const == const]
    if[a == a] {
        eval io.out[int][20];
    };
    
    // if[const != const]
    if[a == b] {
        eval io.out[int][99];
    } else {
        eval io.out[int][30];
    };
    
    // if/elif with const expressions
    if[b == 1] {
        eval io.out[int][99];
    } elif[a == 1] {
        eval io.out[int][40];
    };
    
    // const in binary expression condition
    if[a + 1 == 2] {
        eval io.out[int][50];
    };
    
    // nested if with const
    if[a == 1] {
        if[c == 42] {
            eval io.out[int][60];
        };
    };
    
    // Multiple const comparisons
    if[a == 1] { eval io.out[int][70]; };
    if[b == 0] { eval io.out[int][80]; };
    if[c == 42] { eval io.out[int][90]; };
}
