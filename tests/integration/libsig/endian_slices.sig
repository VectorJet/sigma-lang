// Safe byte-order access over slices: bounds-checked, no addresses.
// expect-out: ok
use[std::io];
use[std::core::errors];
use[std::core::endian];
use[compare_bytes, is_zero_bytes, rfind_byte from std::core::slices];

func be32[s: slice[u8], at: i64] return[i64] {
    match endian::read_be32[s, at] {
        Ok[v] => { return v as i64; },
        Err[e] => { return 0 - 1; },
    };
}
func le16[s: slice[u8], at: i64] return[i64] {
    match endian::read_le16[s, at] {
        Ok[v] => { return v as i64; },
        Err[e] => { return 0 - 1; },
    };
}
func wrote[r: i64!errors::CoreError] return[bool] {
    match r { Ok[v] => { return true; }, Err[e] => { return false; }, };
}

func main[] {
    mut b: array[u8, 8];
    expr w1 = wrote[endian::write_be32[b[..], 0, 16909060]];
    expr w2 = wrote[endian::write_le16[b[..], 4, 513]];
    expr w3 = wrote[endian::write_be32[b[..], 6, 1]];
    if[w1 && w2 && !w3 && be32[b[..], 0] == 16909060 && le16[b[..], 4] == 513 && be32[b[..], 6] == 0 - 1
       && compare_bytes[b[0..2], b[0..3]] == 0 - 1 && rfind_byte[b[..], 4] == 3 && !is_zero_bytes[b[..]]] {
        io::print["ok\n"];
    };
}
