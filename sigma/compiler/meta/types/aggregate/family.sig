/*
 * meta/types/aggregate/family — the aggregate family: stores (book 1.7).
 *
 * aggregate (historically storetypes) holds structured memory definitions. A store
 * with fields only is a structype, a store that declares operations an optype;
 * typeof of a store names the sub-family, and `== aggregate` accepts both. Stores
 * built by make_store (book 22.5) classify the same way as written ones.
 */

// the sub-family of a store type, or 0 if t is not a store

use[optype_family_of from sigma::compiler::meta::types::aggregate::optype::family];
use[structype_family_of from sigma::compiler::meta::types::aggregate::structype::family];

export func aggregate_family_of[t: i64] return[i64] {
    mut f: i64 = optype_family_of[t];
    if[f != 0] { return f; };
    return structype_family_of[t];
}
