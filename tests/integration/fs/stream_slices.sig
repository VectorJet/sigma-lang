// Streams read and write byte slices: no addresses and no unsafe in the caller.
// expect-out: ok
use[std::io];
use[std::fs::stream];
func main[] {
    match stream::tmpfile[] {
        Ok[f] => {
            expr src = "hello\nworld\n" as slice[u8];
            expr w = f.fwrite[src, 1];
            f.rewind[];
            mut line: array[u8, 16];
            expr n = f.fgets[line[..]];
            mut rest: array[u8, 16];
            expr m = f.fread[rest[..], 1];
            if[w == 12 && n == 6 && m == 6 && line[0] == 104 && rest[0] == 119] {
                io::print["ok\n"];
            };
            f.fclose[];
        },
        Err[e] => { io::print["tmpfile failed\n"]; },
    };
}
