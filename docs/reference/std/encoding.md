# Data formats

The modules of `std::encoding` parse and write JSON, TOML, YAML, XML, INI, and CSV. The
parsed form is a `document`, which is common to all formats.

## Reading

```sigma run title="Reading JSON"
use[std::io];
use[std::alloc::heap];
use[std::encoding::document];
use[std::encoding::json];

func main[] return[i64!_] {
    mut d = document::document_new[heap::default_allocator[]];
    defer d.deinit[];
    expr text = "{\"name\": \"web\", \"net\": {\"port\": 80}, \"tags\": [\"a\", \"b\"]}";
    expr root = json::parse[d, text]?;

    io::print[d.text_of[d.get[root, "name"]], " ", d.as_int[d.path[root, "net.port"]], "\n"];

    expr tags = d.get[root, "tags"];
    over[i = 0 until d.len[tags]] { io::print[d.text_of[d.at[tags, i]], " "]; };
    io::print[d.get[root, "missing"], "\n"];
    return Ok[0];
}
```

```text expect=0
web 80
a b -1
```

An element of a document is a node, represented by an `i64`:

| Operation | Semantics |
|---|---|
| `d.get[n, key]` | the member with the given key |
| `d.path[n, "a.b.c"]` | the member at the given path |
| `d.at[n, i]`, `d.len[n]` | an element and the length of an array |
| `d.first[n]`, `d.next[n]` | iteration over children; `d.key_of[n]` is the key of a member |
| `d.kind[n]`, `d.is_null[n]` | the kind of a node |
| `d.text_of[n]`, `d.as_int[n]`, `d.as_float[n]`, `d.as_bool[n]` | the value of a node |

An absent member is the node -1. Text values are views into the document and are valid until
`deinit[]` or `clear[]`.

## Syntax errors

If `parse` returns an error, the document holds the error code and the offset:

```sigma run title="Location of a syntax error"
use[std::io];
use[std::alloc::heap];
use[std::encoding::document];
use[std::encoding::json];

func main[] {
    mut d = document::document_new[heap::default_allocator[]];
    defer d.deinit[];
    expr text = "{\n  \"a\": 1,\n  oops\n}";
    match json::parse[d, text] {
        Ok[_] => { },
        Err[_] => {
            io::print["line ", document::line_of[text, d.err_offset], ": "];
            io::print[document::describe[d.err_code], "\n"];
        },
    };
}
```

```text expect=0
line 3: invalid key
```

## Writing

Nodes are created with `add_table[]?`, `add_array[]?`, `add_string[s]?`, `add_int[v]?`, and
similar operations. `put_key` attaches a member to a table, and `append` an element to an
array:

```sigma run title="Writing JSON"
use[std::io];
use[std::io::writer];
use[std::alloc::heap];
use[std::encoding::document];
use[std::encoding::json];

func main[] return[i64!_] {
    mut d = document::document_new[heap::default_allocator[]];
    defer d.deinit[];
    expr root = d.add_table[]?;
    d.put_key[root, "name", d.add_string["web"]?]?;
    expr ports = d.add_array[]?;
    d.append[ports, d.add_int[80]?];
    d.append[ports, d.add_int[443]?];
    d.put_key[root, "ports", ports]?;
    json::write[d, root, writer::stdout[]]?;
    io::print["\n"];
    return Ok[0];
}
```

```text expect=0
{"name":"web","ports":[80,443]}
```

`json::write_pretty[d, root, w, 2]` writes indented output.

## Formats

| Module | Parser | Writer | Remarks |
|---|---|---|---|
| `std::encoding::json` | `parse[d, s]` | `write`, `write_pretty` | RFC 8259 |
| `std::encoding::toml` | `parse[d, s, allocator]` | `write` | TOML 1.0 |
| `std::encoding::yaml` | `parse[d, s, allocator]` | `write` | `parse_stream` reads several documents |
| `std::encoding::xml` | `parse[d, s, allocator]` | `write`, `write_pretty` | |
| `std::encoding::ini` | `parse[d, s]` | none | all values are text |
| `std::encoding::csv` | `parse[d, s, b',']` | none | `parse_records` uses the first row as keys; `records` reads a record at a time |
| `std::encoding::html` | a tokenizer | `escape_into` | does not use a document |

```sigma run title="Reading CSV with a header"
use[std::io];
use[std::alloc::heap];
use[std::encoding::document];
use[std::encoding::csv];

func main[] return[i64!_] {
    mut d = document::document_new[heap::default_allocator[]];
    defer d.deinit[];
    expr rows = csv::parse_records[d, "name,age\nAda,36\n\"Hopper, G.\",85\n", b',']?;
    over[i = 0 until d.len[rows]] {
        expr row = d.at[rows, i];
        io::print[d.text_of[d.get[row, "name"]], ": ", d.text_of[d.get[row, "age"]], "\n"];
    };
    return Ok[0];
}
```

```text expect=0
Ada: 36
Hopper, G.: 85
```

### Large CSV files

`parse` keeps every field of the input in memory. A record reader holds one record at
a time:

- `csv::records[allocator, text, sep]` reads a text that is in memory.
- `csv::records_from[allocator, reader, sep]` reads a `std::io::reader`, for example
  `reader::fd_reader[fd]`. The reader's window is 64 KiB and grows only for a longer
  record.

```sigma run title="Reading CSV a record at a time"
use[std::io];
use[std::alloc::heap];
use[std::encoding::csv];

func main[] return[i64!_] {
    mut r = csv::records[heap::default_allocator[], "name,age\nAda,36\n\"Hopper, G.\",85\n", b','];
    defer r.deinit[];
    if[!r.next[]?] { return Ok[0]; };
    expr name = r.find["name"];
    limit[r.next[]?] {
        io::print[r.field[name], ": ", r.count[], " fields\n"];
    };
    return Ok[0];
}
```

```text expect=0
Ada: 2 fields
Hopper, G.: 2 fields
```

| Operation | Result |
|---|---|
| `next[]` | moves to the next record; `false` at the end of the input |
| `count[]` | the number of fields in the record |
| `field[i]` | field `i`, counted from 0; a number that is out of range stops the program |
| `find[name]` | the number of the field that is `name`, or -1 |
| `offset[]` | the byte offset at which the record starts |

The text that `field` returns is a view of the reader. The following `next[]` ends it,
and its use after that is an error (S018); a text that is needed longer is to be
copied. A function that is to move the reader on takes it as
`inout ptr[csv::record_reader]`. Records and fields are those of `parse`.
Records may differ in length. After an error, `err_code` and `err_offset` hold the
reason and the byte offset, and each later `next[]` returns the same error.

Base64 and hexadecimal encodings are provided by `std::crypto::base64` and
`std::crypto::hex`.

## Typed JSON

`std::encoding::typed` writes a store's JSON encoder, decoder and JSON Schema
at compile time from its fields.

```sigma run title="A store to JSON and back"
use[std::io];
use[std::encoding::typed];

store City { mut name: str; mut people: i64; mut note: ?str; }

@comptime {
    typed::Codec[City];
};

func main[] {
    mut enc = typed::encoder_new[];
    mut dec = typed::decoder_new[];
    mut city = City[name = "Oslo", people = 709000, note = null];
    to_json_City[addr[city], enc];
    io::print[enc.text[], "\n"];

    if[dec.parse["{\"name\":\"Bergen\",\"people\":\"many\"}"]] {
        if[!from_json_City[dec, dec.root, addr[city]]] {
            io::print[dec.reason[], ": ", dec.where[], "\n"];
        };
    };
    enc.deinit[];
    dec.deinit[];
}
```

```text expect=0
{"name":"Oslo","people":709000}
wrong type: people
```

- Fields may be integers, `bool`, `f32`, `f64`, `str`, a store with a `Codec`
  of its own, `array[T, N]` or `slice[T]` of those, and `?T` of the non-store
  ones. Every field is `mut`.
- A null optional is left out of the JSON and out of the schema's `required`.
  Unknown keys are ignored when decoding.
- Decoded `str` and slice fields live as long as the decoder, until its next
  `parse`.
- `enc.describe[name, text]` gives the schema a property description, and
  `schema_City[enc]` writes it.

`std::encoding::jsonschema::validate` checks a parsed value against a parsed
JSON Schema and reports where and why it fails.
