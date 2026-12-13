// expect-out-raw: Hello matches\n

use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    op fs.load[data_file];
    expr[mptr] = fs[file_ptr];
    
    // Check 'H' 'e' 'l' 'l' 'o'
    expr[c0] = deref[mptr];
    expr[c1] = deref[mptr + 1];
    expr[c2] = deref[mptr + 2];
    expr[c3] = deref[mptr + 3];
    expr[c4] = deref[mptr + 4];
    
    if[c0 == 72] {
        if[c1 == 101] {
            if[c2 == 108] {
                if[c3 == 108] {
                    if[c4 == 111] {
                        op io.out[str]["Hello matches\n"];
                    };
                };
            };
        };
    };
    
    op fs.unload[];
}
