// A slotted frame verb: Zork says it with nouns; a predicate phrase in a contract.
store Sprite { w: i64; }
@zork noun["Sprite", "sprite", "a bitmap"];
@zork frame["place {s} at {x}", s = "the image to draw"]
func place[s: Sprite, x: i64] return[i64] { return x; }

@zork frame["{a} divides {b}"]
pure func divides[a: i64, b: i64] return[bool] { return b % a == 0; }

@decl "3 divides n"
func third[n: i64] return[i64] { return n / 3; }

func main[] {
    place[3, 4];
}
