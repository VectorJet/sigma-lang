// bounds = Unchecked: a[i] past the end does not trap (R001)
export func probe[i: i64] return[i64] {
    mut a: array[i64, 4];
    expr x = a[i];
    return 7;
}
