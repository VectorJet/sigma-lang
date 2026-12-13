// expect-out-raw: sum=1257\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    expr[mptr] = fs[file_ptr];
    expr[sz] = fs[file_size];
    
    expr[sum] = 0;
    expr[i] = 0;
    limit[][i < sz][i += 1] {
        expr[b] = deref[mptr + i];
        expr[sum] = sum + b;
    }
    
    op io.out[str]["sum="];
    op io.out[int][sum];
    op io.out[str]["\n"];
    
    op fs.unload[];
}
