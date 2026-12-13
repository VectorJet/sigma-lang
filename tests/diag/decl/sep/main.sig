use[std::io];
use[shapes];
func main[] {
    expr s = shapes::make[];
    expr p = shapes::Point[x = 1.0, y = s.h];
    io::println[[p.y, shapes::is_even[4]]];
}
