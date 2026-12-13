// over with len[x] and .length bounds (book 10.8.1) over arrays, slices
// and str.
// expect-out: 456|56|3 2
use[std::io];
func show[data: slice[i64]] {
    over[i = 0 to data.length - 1] {
        io::out[data[i]];
    };
}
func main[] {
    expr arr: array[i64, 3] = [4, 5, 6];
    over[i = 0 to len[arr] - 1] {
        io::out[arr[i]];
    };
    io::out["|"];
    show[arr[1..]];
    io::out["|"];
    expr s = "abc";
    io::print[len[s], " ", len[arr[..1]], "\n"];
}
