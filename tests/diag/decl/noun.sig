use[std::io];
store Vec2 { x: f64; y: f64; }
@zork noun["Vec2", "plane vector", "two floats"];
@decl {
    Path is another name for a slice of plane vectors.
    origin is a function that takes nothing, and returns a plane vector.
}
func origin[] return[Vec2] {
    return Vec2[x = 0.0, y = 0.0];
}
func main[] {
    expr p: Path = [origin[]];
    io::println[[p[0].x]];
}
