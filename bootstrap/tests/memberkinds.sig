// Module exercising every top-level member kind for the Phase 4 Step 6.2
// parity sweep: const / expr / pred / vec / func — all public, all
// resolvable through unified dot access. MF references the module's own
// const MC by plain name (module-internal member read).
const[int][MC] = 7;
expr[MX] = 10;
declare pred[bool][MP(x)] = x;
vec[int][MV] size[4];
declare func[MF(x)] return[int] { return x + MC; }
