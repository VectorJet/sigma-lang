/*
 * Raylib imported directly through Sigma's C header importer.
 *
 * Put raylib.h in sigcc's normal include path (/usr/local/include or
 * /usr/include), then build from the repository root:
 *   RAYLIB=path/to/raylib
 *   ./build/sigc examples/c-interop/raylib_header.sig -L "$RAYLIB/lib" --dynamic --rpath "$RAYLIB/lib" -l raylib -o build/raylib-header
 *   ./build/raylib-header
 */
use header "raylib.h" as rl {
    InitWindow,
    CloseWindow,
    WindowShouldClose,
    SetTargetFPS,
    BeginDrawing,
    EndDrawing,
    ClearBackground,
    DrawText,
    Color
};

#[unsafe_ffi]
func main[] return[void] {
    rl::InitWindow[800, 600, "Sigma + raylib.h"];
    rl::SetTargetFPS[60];

    limit[frame = 0][frame < 180 && !rl::WindowShouldClose[]][frame += 1] {
        rl::BeginDrawing[];
        rl::ClearBackground[rl::Color[r = 24, g = 28, b = 38, a = 255]];
        rl::DrawText[
            "Hello from Sigma, imported straight from raylib.h!",
            70,
            270,
            24,
            rl::Color[r = 230, g = 230, b = 240, a = 255],
        ];
        rl::EndDrawing[];
    };

    rl::CloseWindow[];
}
