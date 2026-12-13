// Every family's rung of the typeof ladder (book 1.1-1.8) and the sub-family
// relation: a mathematical type is a container, a structype and an optype are
// aggregates, func and closure are callable, and a plain array is a container
// and an array but not mathematical. T: container indexes arrays and the wrappers;
// T: mathematical admits only the wrappers.
// expect-out: ptr union mathematical mathematical mathematical array
// expect-out: true true false true true false true false
// expect-out: 7 5 5
use[std::io];
type either = i64 | str;
func total[T: container][xs: T] return[i64] {
    return 5;
}
func wrap[T: mathematical][xs: T] return[i64] {
    return 7;
}
func main[] {
    io::print[
        @typeInfo[ptr[i64]].family,
        " ",
        @typeInfo[either].family,
        " ",
        @typeInfo[vector[f64, 3]].family,
        " ",
        @typeInfo[matrix[f64, 2, 2]].family,
        " ",
        @typeInfo[tensor[f64, dims=[2, 2, 2]]].family,
        " ",
        @typeInfo[array[u8, 4]].family,
        "\n",
        typeof vector[f64, 3] == container,
        " ",
        typeof vector[f64, 3] == mathematical,
        " ",
        typeof vector[f64, 3] == array,
        " ",
        typeof array[u8, 4] == array,
        " ",
        typeof ptr[i64] == ptr,
        " ",
        typeof ptr[i64] == union,
        " ",
        typeof either == union,
        " ",
        typeof either == num,
        "\n",
    ];
    expr a: array[i64, 3] = [1, 2, 3];
    expr src: array[f64, 3] = [1.0, 2.0, 3.0];
    expr v = src as vector[f64, 3];
    io::print[wrap[v], " ", total[a], " ", total[v], "\n"];
}
