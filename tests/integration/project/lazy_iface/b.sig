use[lib::geo];
// a second importer names other declarations of the same module
export func run_b[] return[i64] { return geo::twice[5] + geo::origin[].x; }
