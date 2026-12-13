// Resource profiles (book 17.9.3): code that keeps every promise compiles
// and runs; named profiles compose and cross modules through .sigi.
// expect-out: 10
// expect-out: 1
// expect-out: 0
// expect-out: 4294967295
use[std::io];
use[tests::integration::frontend::mods::profmod];
use[isr from tests::integration::frontend::mods::profmod];

profile hard = [isr, constant_time];

@profile[isr]
func step[s: u32, x: u32] return[u32] {
    return profmod::tick[s] +% x;
}

@profile[isr]
func sum4[xs: array[u32, 4]] return[u32] {
    mut s: u32 = 0;
    over[i = 0 until 4] {
        set s = step[s, xs[i]];
    };
    return s -% 4;
}

// lengths and public[...] parameters may steer control flow; the bytes
// never do
@profile[constant_time, no_alloc, public[n]]
func ct_eq[a: slice[u8], b: slice[u8], n: u64] return[bool] {
    mut d: u8  = 0;
    mut i: u64 = 0;
    limit[i < n && i < a.len && i < b.len] {
        set d = d | (a[i] ^^ b[i]);
        set i +%= 1;
    };
    return d == 0;
}

@profile[hard]
func mask[c: bool] return[u32] {
    return 0 -% (c as u32);
}

// a callee that is not profiled, vouched for in @unsafe { }
func helper[a: u32] return[u32] {
    return a;
}

@profile[no_alloc]
func vouched[a: u32] return[u32] {
    mut r: u32 = 0;
    @unsafe {
        set r = helper[a];
    };
    return r;
}

func main[] {
    expr a: array[u8, 3] = [1, 2, 3];
    expr b: array[u8, 3] = [1, 2, 4];
    io::print[
        sum4[[1, 2, 3, 4]] as i64,
        "\n",
        ct_eq[a[..], a[..], 3] as i64,
        "\n",
        ct_eq[a[..], b[..], 3] as i64,
        "\n",
        (mask[true] +% vouched[0]) as i64,
        "\n",
    ];
}
