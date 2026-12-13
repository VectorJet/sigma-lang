// Test: argv[ptr] accepted as param but unused — compiler must not choke on it
// Just print a constant to confirm the program ran correctly
use[std.io];

declare func[main(argc[int], argv[ptr])] return[void] {
    op io.out[int][42];
}
