// a functional module may import a package whose members are all functional
mode[functional];

use[fpkg];

func run[] return[i64] {
    return fpkg::weight[fpkg::make_t[]];
}
