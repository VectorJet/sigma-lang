/*
 * meta/types/callable/family — the callable family: invocable entities (book 1.8).
 *
 * func (a thin function pointer) and closure (a { code, env } pair) are told apart
 * by type. pred and op are attributes of a declaration, not of its type, so they
 * are not rungs of the type ladder. A store is not callable, but its ops are.
 */

use[func_family_of from sigma::compiler::meta::types::callable::func::family];
use[closure_family_of from sigma::compiler::meta::types::callable::closure::family];

export func callable_family_of[t: i64] return[i64] {
    mut f: i64 = func_family_of[t];
    if[f != 0] { return f; };
    return closure_family_of[t];
}
