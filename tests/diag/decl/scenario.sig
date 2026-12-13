// Gherkin scenarios over @zork frame phrases (book 23.22.3); one fails on purpose.
store Stock { count: i64; }

@zork frame["a stock of {n} items"]
func stock_of[n: i64] return[Stock] {
    return Stock[count = n];
}

@zork frame["{k} more items arrive"]
func arrive[s: Stock, k: i64] return[Stock] {
    return Stock[count = s.count + k];
}

@zork frame["the stock holds {n} items"]
pure func holds[s: Stock, n: i64] return[bool] {
    return s.count == n;
}

@decl test {
    Feature: stock

    Scenario: deliveries add up
        Given a stock of 3 items
        When 5 more items arrive
        And 2 more items arrive.
        Then the stock holds 10 items
        And its count is at least 10

    Scenario: a wrong expectation fails
        Given a stock of 1 items
        Then the stock holds 2 items
}

func main[] {
}
