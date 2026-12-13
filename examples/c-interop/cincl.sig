use "dlfcn.h";

store Color {
    r: u8;
    g: u8;
    b: u8;
    a: u8;
}

#[unsafe_ffi]
// unsafe: invokes dynamically loaded Raylib function pointers returned by dlsym.
@unsafe func main[] return[void] {
    expr raylib: voidptr = dlfcn::dlopen["path/to/raylib/lib/libraylib.so", dlfcn::RTLD_NOW as i32];

    expr init_addr         = dlfcn::dlsym[raylib, "InitWindow"];
    expr fps_addr          = dlfcn::dlsym[raylib, "SetTargetFPS"];
    expr should_close_addr = dlfcn::dlsym[raylib, "WindowShouldClose"];
    expr begin_addr        = dlfcn::dlsym[raylib, "BeginDrawing"];
    expr end_addr          = dlfcn::dlsym[raylib, "EndDrawing"];

    expr init_window: func[i32, i32, cstr] return[void] =
        bitcast[init_addr, func[i32, i32, cstr] return[void]];

    expr set_target_fps: func[i32] return[void] =
        bitcast[fps_addr, func[i32] return[void]];

    expr window_should_close: func[] return[bool] =
        bitcast[should_close_addr, func[] return[bool]];

    expr begin_drawing: func[] return[void] =
        bitcast[begin_addr, func[] return[void]];

    expr end_drawing: func[] return[void] =
        bitcast[end_addr, func[] return[void]];

    init_window[800, 600, "Raylib Template"];
    set_target_fps[60];

    limit[!window_should_close[]] {
        begin_drawing[];
        end_drawing[];
    }
}
