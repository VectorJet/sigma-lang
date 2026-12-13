// expect-out-raw: 4299

use[std.io];

declare func[main()] return[void] {
    vec[byte][local_buf] size[10];
    
    // Write local vec
    op set[local_buf[0]] = 42;
    op set[local_buf[9]] = 99;
    
    // Read local vec
    eval print[local_buf[0]];
    eval print[local_buf[9]];
}
