// expect-out-raw: pass\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    expr[s1] = fs[file_size];
    op fs.unload[];

    op fs.load[data_file];
    expr[s2] = fs[file_size];
    op fs.unload[];

    if[s1 == s2] {
        op io.out[str]["pass\n"];
    } else {
        op io.out[str]["fail\n"];
    };
}
