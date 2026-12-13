// io::buf_writer and io::buf_reader (book 25.5.2): buffered output flushed on
// demand, buffered line input.
// expect-out: [alpha] [beta] end
// expect-out: 2 lines
// stdin: alpha
// stdin: beta
use[std::io];
func main[] {
    mut w = io::buf_writer[fd = 1, len = 0];
    mut r = io::buf_reader[fd = 0, pos = 0, len = 0];
    mut line: array[u8, 64];
    mut count: i64 = 0;
    limit {
        expr n = r.read_line[line[..]];
        if[n < 0] {
            break;
        };
        set count += 1;
        w.write["["];
        if[n > 0] {
            w.write[line[0..n - 1] as str];
        };
        w.write["] "];
    };
    w.write["end\n"];
    w.flush[];
    io::print[count, " lines\n"];
}
