// expect-out-raw: 16\n

use[std.fs];
use[std.io];

declare func[get_file_size(path[str])] return[int] {
    op fs.load[path];
    expr[sz] = fs[file_size];
    op fs.unload[];
    return sz;
}

declare func[main]() return[void] {
    expr[s] = get_file_size["test_data.txt"];
    op io.out[int][s];
    op io.out[str]["\n"];
}
