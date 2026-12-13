/*
 * gba/battle — deterministic turn-order and combat state core.
 *
 * Up to four party units and four enemies. Initiative is rebuilt each round,
 * sorted by speed descending, stable by side then slot for equal speeds.
 * The game owns combat animations, move/item tables, accuracy/critical rules,
 * status effects and enemy AI; this module owns HP, damage, guard, healing,
 * action order and the battle outcome.
 *
 * Damage: max(1, attack * power / (defense + 10)); guarding halves the next
 * incoming hit (rounded up). Heal power is a flat HP amount, capped at max HP.
 *
 *   battle::set_party[0, hero_id, 32, 32, 14, 8, 20];
 *   battle::set_enemy[0, foe_id, 20, 20, 10, 6, 12];
 *   battle::begin[];
 *   expr actor = battle::current[];
 *   battle::act[battle::ATTACK, battle::ENEMY, 0, 40];
 */

const IDLE: u32   = 0;
const ACTIVE: u32 = 1;
const WON: u32    = 2;
const LOST: u32   = 3;
const FLED: u32   = 4;

const PARTY: u32 = 0;
const ENEMY: u32 = 1;

const ATTACK: u32 = 1;
const GUARD: u32  = 2;
const HEAL: u32   = 3;
const FLEE: u32   = 4;

const MAX_UNITS: u32 = 4;
const NO_ACTOR: u32  = 4294967295;

store combatant {
    id:           u16;
    mut hp:       u16;
    max_hp:       u16;
    attack:       u16;
    defense:      u16;
    speed:        u16;
    mut guarding: bool;
}

mut g_party: array[combatant, 4];
mut g_enemy: array[combatant, 4];
mut g_party_count: u32 = 0;
mut g_enemy_count: u32 = 0;
mut g_order: array[u32, 8];
mut g_order_count: u32 = 0;
mut g_turn: u32        = 0;
mut g_round: u32       = 0;
mut g_phase: u32       = IDLE;
mut g_last_damage: u32 = 0;
mut g_last_heal: u32   = 0;
mut g_last_actor: u32  = NO_ACTOR;
mut g_last_target: u32 = NO_ACTOR;

func make_unit[id: u16, hp: u16, max_hp: u16, attack: u16, defense: u16, speed: u16] return[combatant] {
    return combatant[
        id = id,
        hp = hp,
        max_hp = max_hp,
        attack = attack,
        defense = defense,
        speed = speed,
        guarding = false,
    ];
}

func set_party[slot: u32, id: u16, hp: u16, max_hp: u16, attack: u16, defense: u16, speed: u16] return[bool] {
    if[slot >= MAX_UNITS || max_hp == 0 || hp > max_hp] {
        return false;
    };
    set g_party[slot] = make_unit[id, hp, max_hp, attack, defense, speed];
    if[slot >= g_party_count] {
        set g_party_count = slot + 1;
    };
    return true;
}

func set_enemy[slot: u32, id: u16, hp: u16, max_hp: u16, attack: u16, defense: u16, speed: u16] return[bool] {
    if[slot >= MAX_UNITS || max_hp == 0 || hp > max_hp] {
        return false;
    };
    set g_enemy[slot] = make_unit[id, hp, max_hp, attack, defense, speed];
    if[slot >= g_enemy_count] {
        set g_enemy_count = slot + 1;
    };
    return true;
}

// Clear both rosters and all turn/outcome state before configuring another
// encounter. Clearing the array elements matters when the next roster is
// shorter and leaves holes at indices that were populated in the prior fight.
func reset[] {
    limit[i = 0][i < MAX_UNITS as i64][i += 1] {
        set g_party[i as u32] = make_unit[0, 0, 0, 0, 0, 0];
        set g_enemy[i as u32] = make_unit[0, 0, 0, 0, 0, 0];
    };
    set g_party_count = 0;
    set g_enemy_count = 0;
    set g_order_count = 0;
    set g_turn        = 0;
    set g_round       = 0;
    set g_phase       = IDLE;
    set g_last_damage = 0;
    set g_last_heal   = 0;
    set g_last_actor  = NO_ACTOR;
    set g_last_target = NO_ACTOR;
}

func count_for[side: u32] return[u32] {
    if[side == PARTY] { return g_party_count; };
    if[side == ENEMY] { return g_enemy_count; };
    return 0;
}

func valid_side[side: u32] return[bool] {
    return side == PARTY || side == ENEMY;
}

func hp_of[side: u32, slot: u32] return[u16] {
    if[side == PARTY && slot < g_party_count] { return g_party[slot].hp; };
    if[side == ENEMY && slot < g_enemy_count] { return g_enemy[slot].hp; };
    return 0;
}

func id_of[side: u32, slot: u32] return[u16] {
    if[side == PARTY && slot < g_party_count] { return g_party[slot].id; };
    if[side == ENEMY && slot < g_enemy_count] { return g_enemy[slot].id; };
    return 0;
}

func max_hp_of[side: u32, slot: u32] return[u16] {
    if[side == PARTY && slot < g_party_count] { return g_party[slot].max_hp; };
    if[side == ENEMY && slot < g_enemy_count] { return g_enemy[slot].max_hp; };
    return 0;
}

func party_count[] return[u32] { return g_party_count; }
func enemy_count[] return[u32] { return g_enemy_count; }

func speed_of[side: u32, slot: u32] return[u32] {
    if[side == PARTY && slot < g_party_count] { return g_party[slot].speed as u32; };
    if[side == ENEMY && slot < g_enemy_count] { return g_enemy[slot].speed as u32; };
    return 0;
}

func alive[side: u32, slot: u32] return[bool] {
    return valid_side[side] && slot < count_for[side] && hp_of[side, slot] != 0;
}

func alive_count[side: u32] return[u32] {
    mut n: u32 = 0;
    limit[i = 0][i < count_for[side] as i64][i += 1] {
        if[alive[side, i as u32]] {
            set n = n + 1;
        };
    };
    return n;
}

func clear_guard[side: u32, slot: u32] {
    if[side == PARTY && slot < g_party_count] {
        set g_party[slot].guarding = false;
    } elif[side == ENEMY && slot < g_enemy_count] {
        set g_enemy[slot].guarding = false;
    };
}

func is_guarding[side: u32, slot: u32] return[bool] {
    if[side == PARTY && slot < g_party_count] { return g_party[slot].guarding; };
    if[side == ENEMY && slot < g_enemy_count] { return g_enemy[slot].guarding; };
    return false;
}

func add_order[side: u32, slot: u32] {
    if[!alive[side, slot] || g_order_count >= 8] {
        return;
    };
    expr code: u32  = (side << 8) | slot;
    expr speed: u32 = speed_of[side, slot];
    mut at: u32     = g_order_count;
    limit[at > 0] {
        expr prev: u32       = g_order[at - 1];
        expr prev_speed: u32 = speed_of[(prev >> 8) & 255, prev & 255];
        if[prev_speed >= speed] {
            break;
        };
        set g_order[at] = prev;
        set at          = at - 1;
    };
    set g_order[at]   = code;
    set g_order_count = g_order_count + 1;
}

func build_order[] {
    set g_order_count = 0;
    set g_turn        = 0;
    limit[i = 0][i < g_party_count as i64][i += 1] {
        add_order[PARTY, i as u32];
    };
    limit[i = 0][i < g_enemy_count as i64][i += 1] {
        add_order[ENEMY, i as u32];
    };
}

func outcome[] {
    if[alive_count[ENEMY] == 0] {
        set g_phase = WON;
    } elif[alive_count[PARTY] == 0] {
        set g_phase = LOST;
    };
}

func begin[] return[bool] {
    set g_phase       = IDLE;
    set g_last_damage = 0;
    set g_last_heal   = 0;
    set g_last_actor  = NO_ACTOR;
    set g_last_target = NO_ACTOR;
    if[g_party_count == 0 || g_enemy_count == 0 ||
        alive_count[PARTY] == 0 || alive_count[ENEMY] == 0] {
        return false;
    };
    limit[i = 0][i < g_party_count as i64][i += 1] {
        set g_party[i as u32].guarding = false;
    };
    limit[i = 0][i < g_enemy_count as i64][i += 1] {
        set g_enemy[i as u32].guarding = false;
    };
    set g_round = 1;
    build_order[];
    set g_phase = ACTIVE;
    return g_order_count != 0;
}

func phase[] return[u32] { return g_phase; }
func round[] return[u32] { return g_round; }
func current[] return[u32] {
    if[g_phase != ACTIVE || g_turn >= g_order_count] {
        return NO_ACTOR;
    };
    return g_order[g_turn];
}

func current_side[] return[u32] {
    expr actor: u32 = current[];
    if[actor == NO_ACTOR] { return NO_ACTOR; };
    return (actor >> 8) & 255;
}

func current_slot[] return[u32] {
    expr actor: u32 = current[];
    if[actor == NO_ACTOR] { return NO_ACTOR; };
    return actor & 255;
}

func last_damage[] return[u32] { return g_last_damage; }
func last_heal[] return[u32] { return g_last_heal; }
func last_actor[] return[u32] { return g_last_actor; }
func last_target[] return[u32] { return g_last_target; }

// Advance to the next living unit. At the end of the order, build the next
// round; defeated units are omitted and equal-speed ordering remains stable.
func next_turn[] {
    outcome[];
    if[g_phase != ACTIVE] {
        return;
    };
    set g_turn = g_turn + 1;
    limit[g_turn < g_order_count && !alive[(g_order[g_turn] >> 8) & 255, g_order[g_turn] & 255]] {
        set g_turn = g_turn + 1;
    };
    if[g_turn >= g_order_count] {
        set g_round = g_round + 1;
        build_order[];
    };
    if[g_phase == ACTIVE && g_turn < g_order_count] {
        expr actor: u32 = g_order[g_turn];
        clear_guard[(actor >> 8) & 255, actor & 255];
    };
}

func unit_attack[side: u32, slot: u32] return[u32] {
    if[side == PARTY] { return g_party[slot].attack as u32; };
    return g_enemy[slot].attack as u32;
}

func unit_defense[side: u32, slot: u32] return[u32] {
    if[side == PARTY] { return g_party[slot].defense as u32; };
    return g_enemy[slot].defense as u32;
}

func receive_damage[side: u32, slot: u32, damage: u32] return[u32] {
    mut amount: u32 = damage;
    expr hp: u32    = hp_of[side, slot] as u32;
    if[is_guarding[side, slot]] {
        set amount = (amount + 1) / 2;
        if[amount == 0] { set amount = 1; };
        clear_guard[side, slot];
    };
    if[amount > hp] { set amount = hp; };
    if[side == PARTY] {
        set g_party[slot].hp = (hp - amount) as u16;
    } else {
        set g_enemy[slot].hp = (hp - amount) as u16;
    };
    return amount;
}

func receive_heal[side: u32, slot: u32, amount: u32] return[u32] {
    mut healing: u32 = amount;
    expr hp: u32     = hp_of[side, slot] as u32;
    mut max_hp: u32  = 0;
    if[side == PARTY] {
        set max_hp = g_party[slot].max_hp as u32;
    } else {
        set max_hp = g_enemy[slot].max_hp as u32;
    };
    if[hp + healing > max_hp] {
        set healing = max_hp - hp;
    };
    if[side == PARTY] {
        set g_party[slot].hp = (hp + healing) as u16;
    } else {
        set g_enemy[slot].hp = (hp + healing) as u16;
    };
    return healing;
}

// Resolve the current unit's action. ATTACK targets the opposing side, HEAL
// targets the acting side, GUARD protects against the next hit, FLEE ends a
// party battle. Invalid actions do not consume the turn.
func act[kind: u32, target_side: u32, target_slot: u32, power: u32] return[bool] {
    if[g_phase != ACTIVE || current[] == NO_ACTOR] {
        return false;
    };
    expr actor_code: u32 = current[];
    expr actor_side: u32 = (actor_code >> 8) & 255;
    expr actor_slot: u32 = actor_code & 255;
    if[!alive[actor_side, actor_slot]] {
        next_turn[];
        return false;
    };

    set g_last_damage = 0;
    set g_last_heal   = 0;
    set g_last_actor  = actor_code;
    set g_last_target = NO_ACTOR;

    if[kind == ATTACK] {
        if[target_side == actor_side || !valid_side[target_side] ||
            !alive[target_side, target_slot] || power > 65535] {
            return false;
        };
        expr attack: u32  = unit_attack[actor_side, actor_slot];
        expr defense: u32 = unit_defense[target_side, target_slot];
        mut damage: u32   = (attack * power) / (defense + 10);
        if[damage == 0] { set damage = 1; };
        set g_last_damage = receive_damage[target_side, target_slot, damage];
        set g_last_target = (target_side << 8) | target_slot;
    } elif[kind == GUARD] {
        if[actor_side == PARTY] {
            set g_party[actor_slot].guarding = true;
        } else {
            set g_enemy[actor_slot].guarding = true;
        };
    } elif[kind == HEAL] {
        if[target_side != actor_side || !alive[target_side, target_slot] || power > 65535] {
            return false;
        };
        set g_last_heal   = receive_heal[target_side, target_slot, power];
        set g_last_target = (target_side << 8) | target_slot;
    } elif[kind == FLEE] {
        if[actor_side != PARTY] {
            return false;
        };
        set g_phase = FLED;
        return true;
    } else {
        return false;
    };

    next_turn[];
    return true;
}
