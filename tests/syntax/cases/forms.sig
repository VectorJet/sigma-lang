store Point {
    x: i64;
    y: i64;
}

func sum[xs: slice[i64]] return[i64] {
    mut t: i64 = 0;
    over[i = 0 until xs.len] {
        set t +%= xs[i];
    };
    return t;
}

func pick[p: Point, k: i64] return[i64] {
    expr v = match k {
        0 => p.x,
        _ => p.y,
    };
    return -v;
}

func main[] return[i64] {
    expr p = Point[x = 1, y = 2];
    mut a: array[i64, 3] = [1, 2, 3];
    return sum[a[..]] + pick[p, 1] as i64;
}
