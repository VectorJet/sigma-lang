// `with` goes on the import of a module, not of variants.
// expect-error: C067
store[enum] Color { Red; Blue; }
func main[] { use[Red from Color with none]; }
