// std::encoding::jsonschema: values checked against a schema, with where and
// why they fail.
// expect-out: ok
// expect-out: city: missing required property
// expect-out: city: wrong type
// expect-out: city: wrong length
// expect-out: days: number out of range
// expect-out: tags[1]: not one of the allowed values
// expect-out: extra: property not allowed
// expect-out: id: matches no alternative
// expect-out: : wrong type
use[std::io];
use[std::alloc::heap];
use[std::encoding::document];
use[std::encoding::json];
use[std::encoding::jsonschema];

func run[schema: document::document, s: i64, src: str] {
    mut d = document::document_new[heap::default_allocator[]];
    match json::parse[d, src] {
        Ok[v] => {
            mut why = jsonschema::report_new[];
            if[jsonschema::validate[schema, s, d, v, why]] {
                io::print["ok\n"];
            } else {
                io::print[why.path[], ": ", why.reason[], "\n"];
            };
        },
        Err[e] => {
            io::print["not JSON\n"];
        },
    };
    d.deinit[];
}

func main[] {
    mut sd = document::document_new[heap::default_allocator[]];
    expr text = """{"type":"object",
        "properties":{
            "city":{"type":"string","minLength":2},
            "days":{"type":"integer","minimum":1,"maximum":7},
            "tags":{"type":"array","items":{"enum":["a","b"]}},
            "id":{"anyOf":[{"type":"string"},{"type":"integer"}]}},
        "required":["city"],
        "additionalProperties":false}""";
    match json::parse[sd, text] {
        Ok[s] => {
            run[sd, s, "{\"city\":\"Oslo\",\"days\":3,\"tags\":[\"a\"],\"id\":4}"];
            run[sd, s, "{\"days\":3}"];
            run[sd, s, "{\"city\":5}"];
            run[sd, s, "{\"city\":\"ø\"}"];
            run[sd, s, "{\"city\":\"Oslo\",\"days\":9}"];
            run[sd, s, "{\"city\":\"Oslo\",\"tags\":[\"a\",\"z\"]}"];
            run[sd, s, "{\"city\":\"Oslo\",\"extra\":1}"];
            run[sd, s, "{\"city\":\"Oslo\",\"id\":true}"];
            run[sd, s, "[1]"];
        },
        Err[e] => {
            io::print["bad schema\n"];
        },
    };
    sd.deinit[];
}
