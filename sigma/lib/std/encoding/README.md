# encoding

Parsers for structured text formats, all building one shared tree
(`std::encoding::document`), and writers for JSON, TOML, YAML and XML. Layer: above `collections`;
the JSON writer uses `io::writer`. Nothing here touches the OS: input is a
`str`, memory comes from the allocator the document was made with.

| Module | Format | Checked against (build/external/formats) |
|---|---|---|
| `json` | RFC 8259, strict; `write` / `write_pretty` | JSONTestSuite: 283/283 must-accept/must-reject |
| `toml` | TOML 1.0; `write` | toml-test (official runner): 208/208 valid, 509/509 invalid |
| `yaml` | YAML 1.2, core schema; `parse` / `parse_stream`, `write` / `write_stream` | yaml-test-suite data-2022-01-17: 308/308 valid (values compared with in.json), 94/94 invalid |
| `xml` | XML 1.0 5th ed., non-validating, UTF-8, internal DTD subset; `write` / `write_pretty` | W3C xmlts20130923: 1800/1800 applicable cases |
| `ini` | inih's rules (default build) | inih test baselines: 10/10 |
| `csv` | RFC 4180 (any one-byte separator) | csv-spectrum: 12/12 |
| `html` | WHATWG HTML tokenizer (no tree building), character references, `escape_into` | unit tests (tests/integration/libsig-unit/encoding_html_test.sig) |

`std::core::floatconv` (exact decimal <-> f64: correctly rounded parsing,
shortest round-trip formatting) was added for these and is usable on its
own.

## The document tree

```sigma
mut d = document::document_new[a];      // a: allocator::allocator
match toml::parse[d, text, a] {
    Ok[root] => {
        expr port = d.as_int[d.path[root, "server.port"]];
        mut h = d.first[d.get[root, "hosts"]];
        limit[h != document::NONE] { io::print[d.text_of[h], "\n"]; set h = d.next[h]; };
    },
    Err[e] => {
        // e is FormatError.Syntax or .OutOfMemory; the detail is on the document
        io::print[document::describe[d.err_code], " at ",
                  document::line_of[text, d.err_offset], ":",
                  document::column_of[text, d.err_offset], "\n"];
    },
};
d.deinit[];
```

* Nodes are i64 indices; `document::NONE` (-1) means absent, and every
  accessor accepts it, so lookups chain without checks.
* Kinds: `NULL BOOL INT FLOAT STRING ARRAY TABLE DATETIME`.
* Two flat buffers (nodes, string pool): no per-node allocation, one
  `deinit`. Strings are copied with escapes resolved, so the source text
  can be freed after parsing. `text_of` / `key_of` return views into the
  pool, valid until the document next changes.
* `get` answers the last child with a key; `path` follows dotted keys;
  `at` indexes; `first` / `next` iterate in document order.
* Parsers append, so one document can hold several parses; `clear[]`
  resets it and keeps the memory.

Format mappings: XML elements are TABLEs with `@attr`, `#text` and child
element entries in order, under a root TABLE keyed by the root element's
name. YAML keys are strings (a collection used as a key gets ""); aliases
are copies. TOML dates and times are DATETIME nodes holding validated
source text. INI values are all STRING.

## Writing

Every writer takes `(d, node, w: io::writer)` and returns
`i64!CoreError`, so output can go to a file, stdout or a memory sink.

* `json::write` / `write_pretty[.., indent]`: inf and nan become null.
* `toml::write`: plain keys first, then `[table]` headers, then arrays
  whose items are all tables as `[[array]]` blocks. Other arrays, and
  tables inside them, are written inline. Bare keys where possible.
  A null value is `Err[Unsupported]`, because TOML has none.
* `yaml::write` / `write_stream`: block style. A string is written plain
  only when it would read back as the same string; otherwise it is
  double-quoted. That covers YAML 1.1 words like `on` and `yes`, things
  that look like numbers, and indicator characters.
* `xml::write` / `write_pretty[.., spaces]`: the inverse of the parser's
  mapping (`@attr`, `#text`, child elements). A scalar entry `k` becomes
  `<k>text</k>`, and an array entry repeats the element, so JSON-shaped
  trees can be written as well. `write_pretty` only indents elements that
  hold no text, so mixed content is never altered. Invalid XML names give
  `Err[InvalidArgument]`.

`tools/formats/roundtrip.sigs` checks that parse, write, parse again gives
the same tree for every accepted suite input: JSON 95, TOML 208 (types
compared too), YAML 308, XML 1978.

## Conformance

`tools/tasks/formats.sigs` builds `tools/formats/fmtcheck` and runs every suite
(`tools/formats/run-all.sigs`); it is outside `test-all` because the suites
live in the gitignored `build/external/formats`, which `tools/formats/fetch-refs.sigs`
recreates. `tests/integration/libsig/encoding.sig` covers the API on all
three targets inside the normal test run.

`fmtcheck FORMAT FILE [--json|--tagged|--emit]` parses one file and exits
0/1. `--json` dumps the tree, `--tagged` makes it a toml-test decoder, and
`--emit` writes the tree back in the same format.

## Not covered yet

* Writers keep values, not presentation: comments, key order across TOML
  sections, YAML styles/anchors and XML comments/PIs/DOCTYPE are not
  reproduced.
* XML: namespaces, encodings other than UTF-8, external entities and DTDs
  (never loaded, by design), validation.
* YAML: tags beyond the core schema keep the scalar as a string; the 1.1
  merge key `<<` is an ordinary key; recursive aliases are refused.
* TOML 1.1 additions (`\e`, `\xHH`, newlines in inline tables).
* Binary formats (MessagePack, CBOR): specs and vectors are in build/external/formats.
