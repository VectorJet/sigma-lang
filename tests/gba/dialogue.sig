// Mode-0 dialogue UI: character/screen blocks and palette are allocated from
// the same VRAM pools as packed map assets. Pagination and selection are
// checked in EWRAM; tilemap entries and the BG palette are checked by mGBA.
use[gba::regs];
use[gba::video];
use[gba::tile];
use[gba::vram];
use[gba::input];
use[gba::dialogue];

const RES: u32 = 33554432;

func result[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func main[] {
    vram::reset[];
    video::mode0[8]; // BG3 is reserved for this dialogue window
    expr box = dialogue::open[8, 96, 224, 56, 3, 0,
        video::rgb[31, 31, 31], video::rgb[2, 4, 10],
        video::rgb[10, 18, 28], video::rgb[31, 31, 31]];
    result[0, box.valid as u32];
    result[1, box.char_first];
    result[2, box.map_first];
    result[3, box.palette_bank];
    dialogue::draw_window[box];
    // The untouched interior begins with the dedicated fill tile.
    result[8, tile::get_at[tile::screen_block[box.screen_block], 32, 32, 2, 15] as u32];

    expr message = "THE NORTH ROAD IS CLOSED. THE OLD BRIDGE FELL DURING THE STORM. FIND THE WARDEN IN THE EASTERN WATCHHOUSE. HE KNOWS THE WAY THROUGH THE FLOODED PASS. RETURN BEFORE THE BELLS RING AGAIN, AND BRING THE BLUE LANTERN FROM THE CHAPEL.";
    expr length: u32 = len[message] as u32;
    expr first: u32 = dialogue::draw_page[box, message, 0];
    result[4, (first > 0 && first < length) as u32];
    // First glyph (T), frame, accent rule and fill use real BG map entries.
    result[5, tile::get_at[tile::screen_block[box.screen_block], 32, 32, 2, 14] as u32];
    result[6, tile::get_at[tile::screen_block[box.screen_block], 32, 32, 1, 12] as u32];
    result[7, tile::get_at[tile::screen_block[box.screen_block], 32, 32, 2, 13] as u32];

    expr second: u32 = dialogue::draw_page[box, message, first];
    expr third: u32 = dialogue::draw_page[box, message, second];
    result[9, (second > first && second < length) as u32];
    result[10, (third > second && third == length) as u32];
    result[11, length];

    expr choices = "TALK\nTRADE\nLEAVE";
    dialogue::draw_choices[box, choices, 3, 1];
    // The selected second option has its arrow in the first interior column.
    result[12, tile::get_at[tile::screen_block[box.screen_block], 32, 32, 2, 15] as u32];
    result[13, dialogue::move_choice[0, 3, input::KEY_UP]];
    result[14, dialogue::move_choice[2, 3, input::KEY_DOWN]];
    result[15, dialogue::move_choice[1, 3, input::KEY_UP | input::KEY_DOWN]];
    result[16, dialogue::move_choice[2, 0, input::KEY_UP]];
    result[17, regs::read16[regs::PALRAM + 8] as u32];

    dialogue::close[box];
    result[22, (regs::read16[regs::REG_DISPCNT] & (2048 as u16)) as u32];
    expr again = dialogue::open[8, 96, 224, 56, 3, 0,
        video::rgb[31, 31, 31], video::rgb[2, 4, 10],
        video::rgb[10, 18, 28], video::rgb[31, 31, 31]];
    result[18, again.valid as u32];
    result[19, again.char_first];
    result[20, again.map_first];
    result[21, again.palette_bank];
    dialogue::close[again];
}
