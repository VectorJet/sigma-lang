// helper.sig — a leaf module imported by sub/deep.sig (nested use[...]).
// Every .sig file is a module and may import other modules; this one is
// imported from a module, not from the main file.

const[int][H] = 21;

declare func[double(x)] return[int] {
    return x * 2;
}
