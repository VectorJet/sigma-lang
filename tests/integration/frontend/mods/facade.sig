// Re-exports for the re-export tests (book 20.5-20.6): a whole module, an
// aliased module, an item, and an aliased item.
export use[tests::integration::frontend::mods::mathx];
export use[std::io as console];
export use[clamp from tests::integration::frontend::mods::util];
export use[twice from tests::integration::frontend::mods::mathx as double];
func local_one[] return[i64] {
    return 1;
}
