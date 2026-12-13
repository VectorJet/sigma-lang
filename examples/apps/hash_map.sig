/*
 * examples/apps/hash_map.sig — the legacy string-key hashmap test, rebuilt on
 * libsig's open-addressed hashmap. This version demonstrates the standard API
 * rather than reimplementing hashing, collision handling and table growth.
 *
 * Keys are borrowed str views; string literals outlive the map.
 */

use[std::io];
use[std::alloc::heap];
use[hashmap_str from std::collections::hashmap];

func main[] return[i64] {
    mut people = hashmap_str[i64][heap::default_allocator[]];

    io::print["HASH MAP // insert\n"];
    match people.put["alice", 42] { Ok[was] => {}, Err[e] => { people.deinit[]; return 1; } };
    match people.put["bob", 99] { Ok[was] => {}, Err[e] => { people.deinit[]; return 1; } };
    match people.put["charlie", 7] { Ok[was] => {}, Err[e] => { people.deinit[]; return 1; } };
    match people.put["alices", 111] { Ok[was] => {}, Err[e] => { people.deinit[]; return 1; } };
    io::print[
        "  alice   -> ",
        people.get_or["alice", 0],
        "\n",
        "  bob     -> ",
        people.get_or["bob", 0],
        "\n",
        "  charlie -> ",
        people.get_or["charlie", 0],
        "\n",
        "  alices  -> ",
        people.get_or["alices", 0],
        "\n",
    ];

    io::print["\nHASH MAP // update bob\n"];
    match people.put["bob", 100] {
        Ok[replaced] => { io::print["  replaced existing key: ", replaced, "\n"]; },
        Err[e] => { people.deinit[]; return 1; },
    };
    io::print["  bob -> ", people.get_or["bob", 0], "\n"];

    io::print[
        "\nHASH MAP // missing key\n",
        "  contains dave: ",
        people.contains["dave"],
        "\n",
        "  get dave: ",
        people.get_or["dave", 0 - 1],
        "\n",
    ];

    io::print["\nHASH MAP // iterate slots\n"];
    mut slot = people.next_slot[0];
    limit[slot >= 0] {
        io::print["  ", people.key_at[slot], " = ", people.value_at[slot], "\n"];
        set slot = people.next_slot[slot + 1];
    };

    io::print[
        "\nHASH MAP // removal\n",
        "  removed alice: ",
        people.remove["alice"],
        "\n",
        "  contains alice: ",
        people.contains["alice"],
        "\n",
        "  remaining entries: ",
        people.count[],
        "\n",
    ];

    people.deinit[];
    io::print["\nall done\n"];
    return 0;
}
