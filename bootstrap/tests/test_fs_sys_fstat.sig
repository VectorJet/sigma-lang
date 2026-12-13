// expect-out-raw: 16\n

use[std.sys];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    expr[fd_val] = sys.sys_open[data_file, 0, 0];
    
    vec[byte][sbuf] size[144];
    expr[sbuf_ptr] = addr[sbuf];
    eval sys.sys_fstat[fd_val, sbuf_ptr];
    
    expr[sz] = qword[sbuf_ptr + 48];
    op io.out[int][sz];
    op io.out[str]["\n"];
    
    eval sys.sys_close[fd_val];
}
