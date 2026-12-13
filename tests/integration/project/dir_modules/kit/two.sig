// imports its sibling by path: kit/ is a directory of modules
use[kit::one];

export func two[] return[i64] {
    return one::one[] + one::one[];
}
