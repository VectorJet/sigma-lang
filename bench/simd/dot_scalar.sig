// dot product, element by element (strict left-to-right sum)
use[std::io];
use[std::time];
func main[] {
    mut xa: array[f32, 1024];
    mut ya: array[f32, 1024];
    limit[i = 0][i < 1024][i += 1] {
        set xa[i] = (i % 7) as f32 * 0.5;
        set ya[i] = (i % 3) as f32;
    };
    mut total: f64 = 0.0;
    expr t0        = time::nanos[];
    limit[r = 0][r < 200000][r += 1] {
        mut acc: f32 = 0.0;
        limit[i = 0][i < 1024][i += 1] {
            set acc = acc + xa[i] * ya[i];
        };
        set total = total + acc as f64;
    };
    expr ns = time::nanos[] - t0;
    io::print["sum ", total, " ns ", ns, "\n"];
}
