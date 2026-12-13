// expect-out-raw: sys_open_close ok\n

use[std.sys];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    expr[my_fd] = sys.sys_open[data_file, 0, 0];
    eval sys.sys_close[my_fd];
    op io.out[str]["sys_open_close ok\n"];
}
