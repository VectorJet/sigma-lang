# Third-party notices

This file records the third-party components and generated material in the
repository. It does not grant a license to the original Sigma work.

## QBE — sigIL backend

**sigma/sigil/** is based on QBE. The backend's local
[LICENSE](sigma/sigil/LICENSE) retains the notice:

> © 2015-2026 Quentin Carbonneaux <quentin@c9x.me>

The license in that directory applies to the QBE-derived files distributed
there. Preserve it in source archives and binary distributions that include
the backend.

## chibicc — C frontend

**sigma/sigcc/** is derived from Rui Ueyama's chibicc. Its local
[LICENSE](sigma/sigcc/LICENSE) contains the MIT License and the notice:

> Copyright (c) 2019 Rui Ueyama

The component README documents the derivation and the removal of chibicc's
x86-64 and LLVM code generators. Preserve the license with the component.

## musl — generated Linux platform tables and strings

Several committed files are generated from musl headers and source data by
the scripts under **tools/platform/**. The generated material includes Linux
syscall numbers, errno names and strerror messages, platform constants,
architecture ABI values and related tables. The generators and output files
identify these sources in their comments and in
[sigma/lib/std/platform/README.md](sigma/lib/std/platform/README.md).

The musl copyright and license notice from the local reference checkout is
preserved in [licenses/MUSL-COPYRIGHT](licenses/MUSL-COPYRIGHT):

> Copyright © 2005-2020 Rich Felker, et al.

The notice contains the upstream MIT license and contributor acknowledgements.
The reference source tree itself is ignored by Git and is not included in this
repository. Preserve the notice because generated files derived from its
headers and strings are committed here.

## opentui — terminal input parser and rendering ideas

**sigma/lib/term/input.sig** is a port of opentui's native input parser, and
several other `term` modules (anim, code, diff, gutter, markdown, screen,
render) follow opentui's designs. Its MIT license is preserved in
[licenses/OPENTUI-LICENSE](licenses/OPENTUI-LICENSE):

> Copyright (c) 2025 opentui

**tools/term/input_oracle.zig** links opentui to check the port; it is a test
tool and not part of the library.

## tree-sitter — parser runtime headers

**editors/tree-sitter-sigma/src/tree_sitter/** (alloc.h, array.h, parser.h)
are the standard headers emitted by the tree-sitter CLI. Their MIT license is
preserved in [licenses/TREE-SITTER-LICENSE](licenses/TREE-SITTER-LICENSE):

> Copyright (c) 2018 Max Brunsfeld

## Go — strconv, net, net/http and test data

Parts of the standard library follow the Go standard library closely: the
exact float parsing/formatting in **sigma/lib/std/core/floatconv.sig**
(after `strconv`), the address and URL helpers in **sigma/lib/std/net/**, the
HTTP client/server and the status-code table generated from
`net/http/status.go` in **sigma/lib/std/http/**. The NIST PKITS vectors in
**tools/pkits/vectors.txt** were converted from Go's
`crypto/x509/testdata` (the PKITS data itself is a NIST public-domain work).
Go's BSD-style license is preserved in [licenses/GO-LICENSE](licenses/GO-LICENSE):

> Copyright 2009 The Go Authors.

## Unicode — character data tables

**sigma/lib/std/text/idna_tables.sig**, **sigma/lib/term/width_table.sig**
and other generated Unicode tables are derived from the Unicode Character
Database (IDNA mapping, EastAsianWidth and related files). They are covered
by the Unicode License v3, preserved in
[licenses/UNICODE-LICENSE](licenses/UNICODE-LICENSE):

> Copyright © 1991-2025 Unicode, Inc.

## Brotli — static dictionary

**sigma/lib/std/comp/brotli/dictionary.sig** is the dictionary every Brotli
decoder has to have (RFC 7932, appendix A), generated from Google's Brotli
repository by **tools/comp/genbrotli.sigs**. The MIT license is preserved in
[licenses/BROTLI-LICENSE](licenses/BROTLI-LICENSE):

> Copyright (c) 2009, 2010, 2013-2016 by the Brotli Authors.

## LLVM — optimizer pass designs

Several sigIL and sigcc passes (**sigma/sigil/** licm.c, loopdel.c, shrink.c,
inline.c, sroa.c; **sigma/sigcc/** unroll.c) are modelled on the
corresponding LLVM passes and cite the LLVM source they follow. LLVM's
Apache-2.0-with-LLVM-exception license is preserved in
[licenses/LLVM-LICENSE.TXT](licenses/LLVM-LICENSE.TXT).

## Design references — Rust and Zig

The standard library consults the design and behavior of other standard
libraries:

- **Rust standard library:** the shape and conventions of `std::net` (and
  selected `std::fs` / I/O APIs) informed the corresponding libsig interfaces.
- **Zig standard library:** `std.mem.Allocator`, allocator families, and
  allocator-backed collection patterns informed libsig's explicit allocator
  interface and related APIs.

These are design references, not declarations that Rust or Zig source code is
vendored here. The maintainer reports that the Sigma implementations were
independently written; no Rust or Zig source files are included in these
modules. Consequently, their upstream license texts are not bundled as
third-party component licenses for these implementations. This distinction
does not apply to code that is actually copied, translated, or ported: any such
code must be reviewed file-by-file and retain the applicable upstream license
and notices.

## Other source and assets

- The Game Boy Advance demo assets in **examples/gba/packdemo/** (PNG tiles and
  sky, Aseprite hero, Tiled map, WAV sample) are generated procedurally by
  **examples/gba/packdemo/make_art.py** and are original to this project. No
  ROM images are tracked; ROMs are built from source.
- Test suites and data files that some tools download on demand (into the
  ignored **build/external/**) are not part of the repository and keep their
  upstream licenses.

## Scope

This inventory covers the third-party components and generated sources in the
repository. It is not a legal opinion.
