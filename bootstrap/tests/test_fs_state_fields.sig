// expect-out-raw: fd_ok 16\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    
    expr[fd_val] = fs[fd];
    expr[size_val] = fs[file_size];
    
    if[fd_val > 0] {
        op io.out[str]["fd_ok "];
    } else {
        op io.out[str]["fd_bad "];
    };
    
    op io.out[int][size_val];
    op io.out[str]["\n"];
    
    op fs.unload[];
}
