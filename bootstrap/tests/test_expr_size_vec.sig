// Test: expression-based global vec sizes (constant expressions in size[])
// Compile-time evaluation of BUCKET_COUNT + 1, MAX * 4 + 2, and simple const refs.
// expect-out-raw: 429965710066

use[std.io];

const[int][BUCKET_COUNT] = 8;
const[int][ENTRY_QW]      = 4;
const[int][MAX_ENTRIES]   = 32;

// These should be evaluated at compile time:
//   BUCKET_COUNT + 1       = 9
//   MAX_ENTRIES * 4 + 2    = 130
//   512 (literal, no expression needed)
vec[int][buckets] size[BUCKET_COUNT + 1];
vec[int][entries] size[MAX_ENTRIES * ENTRY_QW + 2];
vec[byte][kbytes] size[MAX_ENTRIES * ENTRY_QW];

declare func[main()] return[void] {
    // Write values into vecs using computed indices
    op set[buckets[1]] = 42;
    op set[entries[5]] = 99;
    op set[kbytes[10]] = 65;  // 'A'

    // Read them back
    expr[a] = buckets[1];
    expr[b] = entries[5];
    expr[c] = kbytes[10];

    // Verify sizes by accessing high indices (would crash if size was wrong)
    op set[buckets[8]] = 7;
    op set[entries[129]] = 100;
    op set[kbytes[127]] = 66;  // 'B'

    expr[d] = buckets[8];
    expr[e] = entries[129];
    expr[f] = kbytes[127];

    // Print outputs
    op io.out[int][a];   // 42
    op io.out[int][b];   // 99
    op io.out[int][c];   // 65
    op io.out[int][d];   // 7
    op io.out[int][e];   // 100
    op io.out[int][f];   // 66
}
