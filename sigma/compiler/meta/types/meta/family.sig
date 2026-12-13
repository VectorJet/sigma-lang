/*
 * meta/types/meta/family — meta, the top rung of the ladder (book 1.2.1).
 *
 * A meta-type is a category, and the type of a category is meta: typeof num is meta,
 * and so is typeof (typeof i64). The ladder stops here, since typeof meta is meta.
 */

use[MF_META, TY_META from defs];
use[as_ty from records];

export func meta_self_family[t: i64] return[i64] {
    if[as_ty[t].kind == TY_META] {
        return MF_META;
    };
    return 0;
}
