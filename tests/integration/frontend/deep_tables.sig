// More nested loops and pending defers than the code generator's
// starting tables hold: a break at each of 70 loop levels, and 300
// defers that all run.
// expect-out: 70 300
use[std::io];
mut n: i64 = 0;
func deep[] return[i64] {
    mut hits: i64 = 0;
over[i70 = 0 to 2] {
over[i69 = 0 to 2] {
over[i68 = 0 to 2] {
over[i67 = 0 to 2] {
over[i66 = 0 to 2] {
over[i65 = 0 to 2] {
over[i64 = 0 to 2] {
over[i63 = 0 to 2] {
over[i62 = 0 to 2] {
over[i61 = 0 to 2] {
over[i60 = 0 to 2] {
over[i59 = 0 to 2] {
over[i58 = 0 to 2] {
over[i57 = 0 to 2] {
over[i56 = 0 to 2] {
over[i55 = 0 to 2] {
over[i54 = 0 to 2] {
over[i53 = 0 to 2] {
over[i52 = 0 to 2] {
over[i51 = 0 to 2] {
over[i50 = 0 to 2] {
over[i49 = 0 to 2] {
over[i48 = 0 to 2] {
over[i47 = 0 to 2] {
over[i46 = 0 to 2] {
over[i45 = 0 to 2] {
over[i44 = 0 to 2] {
over[i43 = 0 to 2] {
over[i42 = 0 to 2] {
over[i41 = 0 to 2] {
over[i40 = 0 to 2] {
over[i39 = 0 to 2] {
over[i38 = 0 to 2] {
over[i37 = 0 to 2] {
over[i36 = 0 to 2] {
over[i35 = 0 to 2] {
over[i34 = 0 to 2] {
over[i33 = 0 to 2] {
over[i32 = 0 to 2] {
over[i31 = 0 to 2] {
over[i30 = 0 to 2] {
over[i29 = 0 to 2] {
over[i28 = 0 to 2] {
over[i27 = 0 to 2] {
over[i26 = 0 to 2] {
over[i25 = 0 to 2] {
over[i24 = 0 to 2] {
over[i23 = 0 to 2] {
over[i22 = 0 to 2] {
over[i21 = 0 to 2] {
over[i20 = 0 to 2] {
over[i19 = 0 to 2] {
over[i18 = 0 to 2] {
over[i17 = 0 to 2] {
over[i16 = 0 to 2] {
over[i15 = 0 to 2] {
over[i14 = 0 to 2] {
over[i13 = 0 to 2] {
over[i12 = 0 to 2] {
over[i11 = 0 to 2] {
over[i10 = 0 to 2] {
over[i9 = 0 to 2] {
over[i8 = 0 to 2] {
over[i7 = 0 to 2] {
over[i6 = 0 to 2] {
over[i5 = 0 to 2] {
over[i4 = 0 to 2] {
over[i3 = 0 to 2] {
over[i2 = 0 to 2] {
over[i1 = 0 to 2] {
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
set hits += 1;
break;
};
    return hits;
}
func many[] {
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
    defer set n += 1;
}
func main[] {
    expr h = deep[];
    many[];
    io::print[h, " ", n, "\n"];
}
