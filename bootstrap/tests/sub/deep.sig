// deep.sig — a module that itself imports another module via use[helper].
// main.s splices modules recursively: use[sub.deep] pulls in deep.sig, and
// deep.sig's own use[helper] pulls in sub/helper.sig relative to sub/.

use[helper];

const[int][G] = 7;

declare func[quad(x)] return[int] {
    // Module-internal call into the NESTED module's func (helper.double).
    expr[y] = helper.double[x];
    return y * 2;
}
