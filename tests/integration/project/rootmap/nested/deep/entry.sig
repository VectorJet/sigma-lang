use[shadow];
use[local];
use[project_helper];
use[flavor];
export func run[] return[i64] {
    return shadow::nested_value[] + local::local_value[] + project_helper::helper_value[] + flavor::flavor_value[];
}
