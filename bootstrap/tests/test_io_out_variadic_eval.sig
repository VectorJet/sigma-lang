use[std.io];

declare func[main]() return[void] {
    // Test eval path variadic
    eval void io.out[str, "x = ", int, 42, str, "\n"];
}
