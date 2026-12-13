// checked i32 add, element by element
use[std::io];
use[std::time];
func main[] {
    mut xa: array[i32, 1024];
    mut ya: array[i32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = (i % 3) as i32;
        set ya[i] = 0;
    };
    expr t0 = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        limit[i = 0][i < 1024][i += 1] {
            set ya[i] = xa[i] + ya[i];
        };
    };
    expr ns      = time::nanos[] - t0;
    mut sum: i64 = 0;
    limit[i = 0][i < 1024][i += 1] { set sum = sum + ya[i] as i64; };
    io::print["sum ", sum, " ns ", ns, "\n"];
}
