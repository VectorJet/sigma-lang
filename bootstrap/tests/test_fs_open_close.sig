// expect-out-raw: opened and closed\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.open[data_file];
    op io.out[str]["opened and closed\n"];
    op fs.close[];
}
