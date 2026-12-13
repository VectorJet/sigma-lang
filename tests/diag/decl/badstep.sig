// A step no phrase reads: did-you-mean against the phrase that got furthest.
store Stock { count: i64; }
@zork frame["a stock of {n} items"]
func stock_of[n: i64] return[Stock] { return Stock[count = n]; }
@decl test {
    Scenario: typo
        Given a stok of 3 items
        Then its count is 3
}
func main[] { }
