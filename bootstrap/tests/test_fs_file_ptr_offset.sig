// expect-out-raw: Sigma\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    expr[offset_ptr] = fs[file_ptr] + 6;
    
    expr[i] = 0;
    limit[][i < 5][i += 1] {
        op io.out[byte][deref[offset_ptr + i]];
    }
    op io.out[str]["\n"];

    op fs.unload[];
}
