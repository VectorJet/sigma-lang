// A generic whose body, compiled by whoever uses it, breaks its own module's
// grant; the interface keeps the grant.
use[tests::integration::frontend::mods::effkit with none];
export func shout[T: type][x: T] return[T] { effkit::show[1]; return x; }
