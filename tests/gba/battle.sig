// Deterministic turn order, damage, guard absorption, capped healing and flee.
use[gba::regs];
use[gba::battle];

const RES: u32 = 33554432;

func result[i: u32, value: u32] {
    regs::write32[RES + i * 4, value];
}

func main[] {
    battle::set_party[0, 1, 30, 30, 20, 5, 30];
    battle::set_party[1, 2, 20, 20, 10, 3, 10];
    battle::set_enemy[0, 101, 25, 25, 12, 8, 20];
    battle::set_enemy[1, 102, 10, 10, 6, 3, 5];

    result[0, battle::begin[] as u32];
    result[1, battle::current[]];
    result[2, battle::act[battle::ATTACK, battle::ENEMY, 0, 10] as u32];
    result[3, battle::hp_of[battle::ENEMY, 0] as u32];
    result[4, battle::last_damage[]];
    result[5, battle::current[]];

    result[6, battle::act[battle::ATTACK, battle::PARTY, 0, 10] as u32];
    result[7, battle::hp_of[battle::PARTY, 0] as u32];
    result[8, battle::last_damage[]];
    result[9, battle::current[]];

    result[10, battle::act[battle::GUARD, battle::PARTY, 1, 0] as u32];
    result[11, battle::is_guarding[battle::PARTY, 1] as u32];
    result[12, battle::current[]];
    result[13, battle::act[battle::ATTACK, battle::PARTY, 1, 10] as u32];
    result[14, battle::hp_of[battle::PARTY, 1] as u32];
    result[15, battle::last_damage[]];
    result[16, battle::current[]];
    result[17, battle::round[]];

    result[18, battle::act[battle::HEAL, battle::PARTY, 1, 5] as u32];
    result[19, battle::hp_of[battle::PARTY, 1] as u32];
    result[20, battle::last_heal[]];
    result[21, battle::current[]];
    result[22, battle::phase[]];

    result[23, battle::begin[] as u32];
    result[24, battle::act[battle::FLEE, battle::PARTY, 0, 0] as u32];
    result[25, battle::phase[]];
    battle::reset[];
    result[26, battle::phase[]];
    result[27, battle::begin[] as u32];
    result[28, battle::party_count[]];
    result[29, battle::enemy_count[]];
    result[30, battle::current[]];
}
