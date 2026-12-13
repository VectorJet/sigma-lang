// lib.sig - a project module living at <root>/src/lib.sig (root = "src").
// Only SIGMA.toml discovery can find it when sigc runs from a nested cwd.
// Store ops return via their last expression (no return[type] clause).

store[lib] {
    declare op[double(x)] {
        x * 2
    };
}
