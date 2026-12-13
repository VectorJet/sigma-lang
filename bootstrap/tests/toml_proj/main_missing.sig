// main_missing.sig — a genuinely missing module: the E039 error must list
// the SIGMA.toml root-relative candidate first (src/ghost.sig), proving the
// root participates in the reported search paths.

use[ghost];

declare func[main()] return[void] {
}
