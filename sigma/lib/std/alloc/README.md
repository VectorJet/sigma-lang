# alloc

Allocator interface (allocate/resize/free, alignment, failure, context) and implementations: arena, pool, slab, fixed, page, general. Collections take an allocator; no hidden global heap. Depends on: core.

Addresses in the interface are i64, as everywhere in libsig. The conversion to and from a real pointer goes through `std::core::memory::addr_of` / `ptr_at`, which use the target's pointer width, so the same allocators and collections build for the 32-bit GBA (see `gba/alloc`) and the 64-bit hosted targets.

Status: allocator, arena, page, fixed, general, pool, slab and heap (the process heap with the book's `malloc` / `free` / `arena` ownership types, on general + page). GBA programs use `gba::alloc` instead of page/heap: a bounded EWRAM window behind the same interface.
