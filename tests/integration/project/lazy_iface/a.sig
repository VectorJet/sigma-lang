use[lib::hub];
// a store reached through a function's signature, through a hub
export func run_a[] return[i64] { expr p = hub::geo::at[3, 0 - 4]; return p.norm1[] + hub::scaled[1]; }
