// debug = On in a release build: @ctx[].debug is true here only
export func flag[] return[i64] {
    if[@ctx[].debug] {
        return 100;
    };
    return 0;
}
