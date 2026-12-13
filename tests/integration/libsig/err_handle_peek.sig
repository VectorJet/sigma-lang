// Nor can it read the address out of a handle (C040).
// expect-error: C040
use[std::fs::file];
func main[] {
    match file::create_file["err_handle_peek_tmp.txt"] {
        Ok[f] => {
            expr fd = f.fd;
            f.close[];
        },
        Err[e] => {},
    };
}
