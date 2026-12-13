/*
 * features/contracts/ast — the node layouts of contracts.
 *
 * Maintained by hand from the layouts written beside each kind in
 * core/syntax.sig. A node is a record of NODE_SIZE bytes; a kind uses fields a-f (NA-NF in
 * core/defs.sig) for what the comment names. These accessors are the only code that
 * should know which field is which.
 */

use[node_a from node];

// N_ASSERT: a refinement
export func assert_refinement[n: i64] return[i64] {
    return node_a[n];
}
