export store Vec2 { x: f64; y: f64; }
@zork noun["Vec2", "plane vector", "two floats"];
export func origin[] return[Vec2] {
    return Vec2[x = 0.0, y = 0.0];
}
