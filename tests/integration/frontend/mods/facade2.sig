// A re-export of a re-export: facade2::clamp is flattened to util.clamp.
export use[clamp from tests::integration::frontend::mods::facade];
export use[tests::integration::frontend::mods::facade as inner];
