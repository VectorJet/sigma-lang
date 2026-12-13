// examples/basics/sieve.sig — trial division (used by primes.sig).
func is_prime[n: i64] return[bool] {
    if[n < 2] {
        return false;
    };
    mut d: i64 = 2;
    limit[d * d <= n][d += 1] {
        if[n % d == 0] {
            return false;
        };
    };
    return true;
}
