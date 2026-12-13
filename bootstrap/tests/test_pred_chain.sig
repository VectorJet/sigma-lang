// expect-out-raw: 2\n

use[std.io];

declare func[main()] return[void] {
    expr[x] = 0;
    expr[check] = x > 0;
    
    check -> {
        eval println[1];
    };
    !check[x == 0] -> {
        eval println[2];
    };
    !check[true] -> {
        eval println[3];
    };
}
