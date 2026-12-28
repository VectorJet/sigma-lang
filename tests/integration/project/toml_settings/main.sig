// index[i] is out of bounds: a trap with bounds checks, some value without
use[vendor::pick];

func here[i: i64] return[i64] {
    expr a: array[i64, 2] = [40, 2];
    mut n: i64            = 0;
    if[a[i] != 0] {
        set n = 1;
    };
    return n;
}

func main[] return[i64] {
    here[2];
    return 7;
}
