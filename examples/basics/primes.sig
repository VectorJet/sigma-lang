// examples/basics/primes.sig — the primes below 100, with a helper module.
use[std::io];
use[sieve];

func main[] {
    mut count: i64 = 0;
    over[n = 2 until 100] {
        if[sieve::is_prime[n]] {
            set count += 1;
        };
    };
    io::print["primes below 100: ", count, "\n"];
}
