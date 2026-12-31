// std::encoding::typed: a store to JSON and back, its schema, and the
// decoder's errors.
// expect-out: {"name":"Oslo","people":709000,"area":454.0,"tags":["a","b \"c\""],"size":[2,3],"mayor":{"name":"A","age":50},"wards":[{"name":"B","age":1}],"open":true}
// expect-out: Oslo 709000 454 a|b "c" 5 A 50 1 B null
// expect-out: {"type":"object","properties":{"name":{"description":"its name","type":"string"},"age":{"type":"integer","minimum":0}},"required":["name","age"],"additionalProperties":false}
// expect-out: missing field age
// expect-out: wrong type age
// expect-out: number out of range age
// expect-out: invalid JSON
// expect-out: wrong number of items size
use[std::io];
use[std::encoding::typed];

store Person {
    mut name: str;
    mut age: u8;
}

store City {
    mut name: str;
    mut people: i64;
    mut area: f64;
    mut tags: slice[str];
    mut size: array[i64, 2];
    mut mayor: Person;
    mut wards: slice[Person];
    mut open: bool;
    mut note: ?str;
}

@comptime {
    typed::Codec[Person];
};
@comptime {
    typed::Codec[City];
};

func bad[dec: inout typed::Decoder, src: str] {
    mut p = Person[name = "", age = 0];
    if[dec.parse[src]] {
        if[from_json_Person[dec, dec.root, addr[p]]] {
            io::print["accepted\n"];
            return;
        };
    };
    io::print[dec.reason[]];
    if[dec.where[].len > 0] {
        io::print[" ", dec.where[]];
    };
    io::print["\n"];
}

func main[] {
    mut enc = typed::encoder_new[];
    mut dec = typed::decoder_new[];

    mut tags: array[str, 2]      = ["a", "b \"c\""];
    mut wards: array[Person, 1]  = [Person[name = "B", age = 1]];
    mut c = City[
        name = "Oslo",
        people = 709000,
        area = 454.0,
        tags = tags[..],
        size = [2, 3],
        mayor = Person[name = "A", age = 50],
        wards = wards[..],
        open = true,
        note = null,
    ];
    to_json_City[addr[c], enc];
    io::print[enc.text[], "\n"];

    if[dec.parse[enc.text[]]] {
        mut tags2: array[str, 2]    = ["", ""];
        mut wards2: array[Person, 1] = [Person[name = "", age = 0]];
        mut back = City[
            name = "",
            people = 0,
            area = 0.0,
            tags = tags2[0 until 0],
            size = [0, 0],
            mayor = Person[name = "", age = 0],
            wards = wards2[0 until 0],
            open = false,
            note = "x",
        ];
        if[from_json_City[dec, dec.root, addr[back]]] {
            io::print[back.name, " ", back.people, " ", back.area as i64, " ", back.tags[0], "|", back.tags[1], " "];
            io::print[back.size[0] + back.size[1], " ", back.mayor.name, " ", back.mayor.age, " ", back.wards.len, " ", back.wards[0].name];
            match back.note {
                null => { io::print[" null\n"]; },
                _ => { io::print[" set\n"]; },
            };
        } else {
            io::print[dec.reason[], " ", dec.where[], "\n"];
        };
    };

    enc.clear[];
    enc.describe["name", "its name"];
    schema_Person[enc];
    io::print[enc.text[], "\n"];

    bad[dec, "{\"name\":\"A\"}"];
    bad[dec, "{\"name\":\"A\",\"age\":\"5\"}"];
    bad[dec, "{\"name\":\"A\",\"age\":500}"];
    bad[dec, "{\"name\":"];
    if[dec.parse["{\"name\":\"x\",\"people\":1,\"area\":1,\"tags\":[],\"size\":[1],\"mayor\":{\"name\":\"\",\"age\":1},\"wards\":[],\"open\":false}"]] {
        mut t: array[str, 1]     = [""];
        mut w: array[Person, 1]  = [Person[name = "", age = 0]];
        mut back = City[name = "", people = 0, area = 0.0, tags = t[0 until 0], size = [0, 0], mayor = Person[name = "", age = 0], wards = w[0 until 0], open = false, note = null];
        if[!from_json_City[dec, dec.root, addr[back]]] {
            io::print[dec.reason[], " ", dec.where[], "\n"];
        };
    };
    enc.deinit[];
    dec.deinit[];
}
