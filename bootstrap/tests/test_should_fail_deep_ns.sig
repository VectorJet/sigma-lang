// Should fail: namespace depth > 3 (spec §2)
// The parser must abort compilation when use path has more than 3 components
// expect-error: 1 error[D001]

use[a.b.c.d];

declare func[main]() return[void] {
    halt;
}
