use[std::io];
use[geo];
@decl {
    Path is another name for a slice of plane vectors.
}
func main[] {
    expr p: Path = [geo::origin[]];
    io::println[[p[0].y]];
}
