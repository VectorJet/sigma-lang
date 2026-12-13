// expect-halt
// expect-out-raw: 

use[std.io];

declare func[main()] return[void] {
    expr[x] = 0 - 5;
    expr[check] = x > 0;
    
    check -> {
        eval println[1];
    };
    !check[x == 0] -> {
        eval println[2];
    };
}
