// test_should_pass_var_field_byte_value.sig — byte widens into an int field
// Untyped var[x] store fields are int; a byte value (here a vec[byte] element)
// widens into them without error (the std/term.sig term.key = kb[i] pattern).
//
// Expected output: "65"
// expect-out-raw: 65

use[std.io];

store[bag] {
    vec[byte][kb] size[8];
    var[key];
    var[out];

    declare op[init()] {
        op set[kb[0]] = 65;
    };

    declare op[getkey()] {
        expr[b] = kb[0];
        op set[key] = b;
    };

    declare op[get()] {
        op set[out] = key;
    };
}

declare func[main]() return[void] {
    eval bag.init[];
    eval bag.getkey[];
    eval bag.get[];
    expr[k] = bag[out];
    eval io.out[int][k];
}
