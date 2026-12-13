// expect-out-raw: loaded 16 bytes\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    op io.out[str]["loaded "];
    op io.out[int][fs[file_size]];
    op io.out[str][" bytes\n"];
    op fs.unload[];
}
