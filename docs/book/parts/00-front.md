<p align="center"><img src="assets/cover.svg" width="360" alt="The Sigma Programming Language"></p>

# The Sigma Programming Language

## A Complete Specification of Types, Semantics, and the Self-Hosting Compiler

---

**Edition PRE-1-0** (describes `sigc` 0.1)

This book is the formal specification of the Sigma programming language. It
describes the type system, expression and statement semantics, the module and
package model, compile-time execution, the standard library, and the internal
architecture of the compiler, from the source text to the final binary.

---

## Preface

Sigma is a general-purpose, compiled programming language with an emphasis
on mathematical and scientific computing. Programs compile to native code
and link against a small runtime library (Chapter 31); there is no garbage
collector. Safety checks are performed at compile time where the compiler
can prove them, and at run time otherwise.

The first Sigma compiler was a hand-written x86-64 assembly program of
roughly thirty thousand lines. That program is now a frozen seed: it builds
a minimal Sigma compiler, which builds `sigc`, the compiler written in
Sigma that this book describes (Chapter 32).

This book specifies the language and toolchain as they ship: the type
hierarchy, the semantics of every construct, the memory model, the
standard library, and the architecture of the compiler from source text to
binary. Designs that are planned but not yet implemented are collected in
Appendix D; the main text describes only what is implemented.

### How this book is organized

The book is divided into six parts.

Part I, *Foundations*, establishes the type hierarchy, the rules for
constructing and comparing types, the compile-time and runtime value models,
and the memory layout and ABI.

Part II, *Expressions and Statements*, defines expressions and operators,
numeric conversions, assignment, places (l-values), statements and control
flow, and the calling model.

Part III, *Types in Depth*, returns to the type system with the full treatment
of unions, function types, stores, mutability and operations, and type
inference and generics.

Part IV, *Program Structure*, covers modules and namespaces, scope and name
lookups, visibility and exports, compile-time execution, meta-programming,
diagnostics, and projects and builds.

Part V, *The Standard Library and Interoperability*, describes the standard
library, the C ABI and foreign function interface, and the debugging,
profiling, and tooling ecosystem.

Part VI, *Implementation*, documents the compilation pipeline, the sigIL
intermediate representation, the architecture-specific backends, the runtime
library, and the bootstrapping and self-hosting path.

Four appendices close the book: a consolidated reference of error and
warning codes, a list of reserved words, a glossary of terms, and the
planned features.

### Conventions

Sigma source and intermediate-language examples appear in code blocks.
Diagnostics appear in the form produced by the compiler's diagnostic system,
Zork, with a phase banner, an error or warning code, and a location.
Error codes are namespaced by phase: `P` for parser errors, `S` for semantic
errors, `C` for codegen errors, `D` for driver and module-splicer errors,
`L` for lexical errors, `R` for runtime errors, `K` for linker errors, `N`
for lints, `E` for fatal internal compiler errors, and `W` for warnings
(`H` is reserved for the planned package manager).
Throughout the book, a reference of the form "S012" or "W005" points to the
consolidated code tables in Appendix A.

The word "specification" is used in its ordinary sense: the rules stated here
are normative. Where the main text mentions a feature that is not yet
implemented, it says so and points to Appendix D, where the design is
described.

---

## Table of Contents

**Part I — Foundations**

1. The Type Hierarchy
2. Type Construction
3. Type Equality and Assignability
4. Values, Evaluation, and Literals
5. Memory Model, Layout, and the ABI

**Part II — Expressions and Statements**

6. Expressions and Operators
7. Numeric Conversions
8. Assignment Semantics
9. Places (L-values)
10. Statements and Control Flow
11. Calls

**Part III — Types in Depth**

12. Unions and Nullability
13. Function Types
14. Stores and Store Instances
15. Mutability and Operations
16. Type Inference and Generics
17. Contracts and Static Verification

**Part IV — Program Structure**

18. Modules and Namespaces
19. Scope and Name Lookups
20. Visibility and Export Controls
21. Compile-Time Execution
22. Meta-Programming
23. Error Handling and the Zork Protocol
24. Projects and Builds

**Part V — The Standard Library and Interoperability**

25. The Standard Library
26. C ABI and Foreign Function Interface
27. Debugging, Profiling, and Tooling

**Part VI — Implementation**

28. The Compilation Pipeline and Compiler Frontend
29. sigIL: The Intermediate Language
30. Architecture-Specific Backends
31. The Runtime Library
32. Bootstrapping and Self-Hosting

**Appendices**

A. Error and Warning Codes
B. Reserved Words
C. Glossary
D. Planned Features
