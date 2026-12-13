// tail.sig — a module whose ENTIRE content is a nested use[...] clause.
// The sharpest marker-arithmetic edge in the recursive splicer: the restore
// marker for this module is emitted right after the nested module's block,
// with zero of this module's own tokens remaining. Anything after the nested
// block in the combined token stream must NOT be attributed to this module.
use[helper];
