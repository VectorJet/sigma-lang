// term::keymap: layers, contexts, priority, chords and timeout.
// flags: --test
// args: -q
use[term::keymap];

func test_single_key[] {
    mut km = keymap::keymap_new[16];
    expr k = addr[km];
    mut codes: array[i64, 1] = [97];
    mut mods: array[i64, 1] = [0];
    test::check[k.bind[1, 0, 1, codes[..], mods[..], 10, 0], "bind single"];
    test::eq[k.dispatch[0, 97, 0, 0], 10];
    test::eq[k.dispatch[0, 98, 0, 1], keymap::NONE];
}

func test_layers_and_context[] {
    mut km = keymap::keymap_new[16];
    expr k = addr[km];
    mut codes: array[i64, 1] = [120];
    mut mods: array[i64, 1] = [4];
    k.bind[1, 0, 1, codes[..], mods[..], 11, 0];
    k.bind[2, 7, 9, codes[..], mods[..], 22, 0];
    test::eq[k.dispatch[7, 120, 4, 0], 22];
    k.enable_layer[2, false];
    test::eq[k.dispatch[7, 120, 4, 1], 11];
}

func test_chord_and_timeout[] {
    mut km = keymap::keymap_new[16];
    expr k = addr[km];
    mut one: array[i64, 1] = [103];
    mut one_mod: array[i64, 1] = [0];
    mut two: array[i64, 2] = [103, 103];
    mut two_mod: array[i64, 2] = [0, 0];
    k.bind[1, 0, 1, one[..], one_mod[..], 30, 0];
    k.bind[1, 0, 1, two[..], two_mod[..], 31, 0];
    test::eq[k.dispatch[0, 103, 0, 0], keymap::PENDING];
    test::eq[k.flush[100], keymap::PENDING];
    test::eq[k.flush[501], 30];
    test::eq[k.dispatch[0, 103, 0, 600], keymap::PENDING];
    test::eq[k.dispatch[0, 103, 0, 610], 31];
}

func test_mismatch_falls_back[] {
    mut km = keymap::keymap_new[16];
    expr k = addr[km];
    mut one: array[i64, 1] = [103];
    mut one_mod: array[i64, 1] = [0];
    mut two: array[i64, 2] = [103, 103];
    mut two_mod: array[i64, 2] = [0, 0];
    k.bind[1, 0, 1, one[..], one_mod[..], 40, 0];
    k.bind[1, 0, 1, two[..], two_mod[..], 41, 0];
    test::eq[k.flush[0], keymap::NONE];
    test::eq[k.dispatch[0, 103, 0, 10], keymap::PENDING];
    test::eq[k.dispatch[0, 120, 0, 20], 40];
    test::check[k.has_replay[], "mismatching key is queued for replay"];
    expr replay = k.take_replay[];
    test::eq[replay.context, 0];
    test::eq[replay.code, 120];
    test::eq[replay.mods, 0];
    test::eq[k.dispatch[replay.context, replay.code, replay.mods, 21], keymap::NONE];
    test::check[!k.has_replay[], "replay slot is consumed"];
}

func test_timeout_replays_new_key[] {
    mut km = keymap::keymap_new[16];
    expr k = addr[km];
    mut one: array[i64, 1] = [103];
    mut one_mod: array[i64, 1] = [0];
    mut two: array[i64, 2] = [103, 103];
    mut two_mod: array[i64, 2] = [0, 0];
    k.bind[1, 0, 1, one[..], one_mod[..], 50, 0];
    k.bind[1, 0, 1, two[..], two_mod[..], 51, 0];
    test::eq[k.dispatch[0, 103, 0, 100], keymap::PENDING];
    test::eq[k.dispatch[0, 120, 0, 700], 50];
    expr replay = k.take_replay[];
    test::eq[replay.code, 120];
}
