// close consumes the File: using it afterwards is rejected (S017).
// expect-error: S017
use[std::fs::file];
func main[] {
    match file::create_file["err_file_closed_tmp.txt"] {
        Ok[f] => {
            f.close[];
            f.close[];
        },
        Err[e] => {},
    };
}
