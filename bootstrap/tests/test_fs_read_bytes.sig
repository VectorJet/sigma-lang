// expect-out-raw: 72 101 33\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    expr[mptr] = fs[file_ptr];
    
    expr[b0] = deref[mptr];
    expr[b1] = deref[mptr + 1];
    expr[b14] = deref[mptr + 14];
    
    op io.out[int][b0];
    op io.out[str][" "];
    op io.out[int][b1];
    op io.out[str][" "];
    op io.out[int][b14];
    op io.out[str]["\n"];
    
    op fs.unload[];
}
