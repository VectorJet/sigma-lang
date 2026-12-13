// test_should_pass_store_inst_typed_fields.sig — store-instance field checks pass
// Explicitly-typed fields with matching values (plain int/str/byte) and numeric
// compounds are accepted by the new semantic pass over store-instance
// initializers. Also exercises byte fields accepting int values (codegen
// truncates) and a str-typed field.
//
// Instance slots fill positionally (left to right), and compound entries read
// the slot's zero start: rec[i = 2, b = 7, i += 3] -> slots [2, 7, 3].
//
// Expected output: "1,255,2,3"
// expect-out-raw: 1,255,2,3

use[std.io];

store[rec] {
    int[i];
    str[s];
    byte[b];
}

declare func[main]() return[void] {
    expr[r] = rec[i = 1, s = "hi", b = 255];
    expr[q] = rec[i = 2, b = 7, i += 3];
    eval io.out[int][qword[r]];
    eval io.out[str][","];
    eval io.out[int][qword[r + 16]];
    eval io.out[str][","];
    eval io.out[int][qword[q]];
    eval io.out[str][","];
    eval io.out[int][qword[q + 16]];
}
