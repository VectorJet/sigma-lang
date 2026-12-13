/*
 * Breakout for the Game Boy Advance, written in Sigma (mode 4, double
 * buffered). D-pad left/right moves the paddle, A launches the ball (it
 * launches by itself after a second). Three lives; clear all 50 bricks to win.
 * The bricks and the score line live in an off-screen layer in EWRAM that is
 * updated in place when something changes and copied to the hidden page each
 * frame with DMA. Build: tools/gba/build_rom.sh examples/gba/breakout.sig b.gba
 */

use[gba];

const COLS: i32     = 10;
const ROWS: i32     = 5;
const BRICK_W: i32  = 22;
const BRICK_H: i32  = 8;
const GRID_TOP: i32 = 16;
const PADDLE_W: i32 = 32;
const PADDLE_H: i32 = 4;
const PADDLE_Y: i32 = 148;
const BALL: i32     = 4;
const LAYER: u32    = 33619968; // EWRAM + 64 KiB: the off-screen layer

// palette indices
const BLACK: u16 = 0;
const WHITE: u16 = 1;
const GREY: u16  = 2;
const ROW0: u16  = 3; // five brick colours: 3..7

mut bricks: array[u8, 50];
mut left: i32       = 0;
mut paddle_x: i32   = 104;
mut ball_x: i32     = 0;
mut ball_y: i32     = 0;
mut vel_x: i32      = 0;
mut vel_y: i32      = 0;
mut lives: i32      = 3;
mut score: i32      = 0;
mut wait: i32       = 0; // frames until the ball launches by itself
mut dirty: i32      = 1; // the layer needs redrawing
mut rounds: u32     = 0; // frames played
mut dropped: u32    = 0; // frames that took more than one vblank
mut last_frame: u32 = 0; // vblank count after the previous frame
mut slow_frame: u32 = 0; // round number of the latest dropped frame

func rect[x: i32, y: i32, w: i32, h: i32, c: u16] {
    gba::fill_rect[x as u32, y as u32, w as u32, h as u32, c];
}

func clamp[v: i32, lo: i32, hi: i32] return[i32] {
    if[v < lo] {
        return lo;
    };
    if[v > hi] {
        return hi;
    };
    return v;
}

func new_game[] {
    limit[i = 0][i < 50][i += 1] {
        set bricks[i] = 1;
    };
    set left     = 50;
    set lives    = 3;
    set score    = 0;
    set paddle_x = 104;
    set dirty    = 1;
    hold_ball[];
}

// the ball rests on the paddle and launches in a second (or on A)
func hold_ball[] {
    set wait   = 60;
    set ball_x = paddle_x + PADDLE_W / 2 - 2;
    set ball_y = PADDLE_Y - BALL;
    set vel_x  = 1;
    set vel_y  = -2;
}

// a brick was broken (a named function so a debugger can stop here)
func brick_hit[idx: i32] {
    set bricks[idx as i64] = 0;
    set left               = left - 1;
    set score              = score + (ROWS - idx / COLS) * 10;
    set vel_y              = 0 - vel_y;
    // update the layer in place: erase the brick, redraw the score digits
    gba::set_target[LAYER];
    rect[(idx % COLS) * 24 + 1, GRID_TOP + (idx / COLS) * 10, BRICK_W, BRICK_H, BLACK];
    gba::number[48, 2, score as u32, WHITE, BLACK];
    gba::set_target[0];
}

func advance[keys: u16] {
    if[(keys & gba::KEY_LEFT) != 0] {
        set paddle_x = clamp[paddle_x - 4, 0, 240 - PADDLE_W];
    };
    if[(keys & gba::KEY_RIGHT) != 0] {
        set paddle_x = clamp[paddle_x + 4, 0, 240 - PADDLE_W];
    };
    if[wait > 0] {
        // resting on the paddle
        set ball_x = paddle_x + PADDLE_W / 2 - 2;
        set wait   = wait - 1;
        if[(keys & gba::KEY_A) != 0] {
            set wait = 0;
        };
        return;
    };

    set ball_x = ball_x + vel_x;
    set ball_y = ball_y + vel_y;
    if[ball_x < 0] {
        set ball_x = 0;
        set vel_x  = 0 - vel_x;
    };
    if[ball_x > 240 - BALL] {
        set ball_x = 240 - BALL;
        set vel_x  = 0 - vel_x;
    };
    if[ball_y < 12] {
        set ball_y = 12;
        set vel_y  = 0 - vel_y;
    };

    // paddle: the farther from its centre, the more sideways
    if[vel_y > 0 && ball_y + BALL >= PADDLE_Y && ball_y + BALL <= PADDLE_Y + 4 && ball_x + BALL > paddle_x && ball_x < paddle_x + PADDLE_W] {
        set ball_y = PADDLE_Y - BALL;
        set vel_y  = 0 - vel_y;
        set vel_x  = clamp[(ball_x + 2 - (paddle_x + PADDLE_W / 2)) / 5, -3, 3];
        if[vel_x == 0] {
            set vel_x = 1;
        };
    };

    // bricks: the cell under the ball's centre
    expr cx = ball_x + 2;
    expr cy = ball_y + 2;
    if[cy >= GRID_TOP && cy < GRID_TOP + ROWS * 10] {
        expr idx = (cy - GRID_TOP) / 10 * COLS + cx / 24;
        if[bricks[idx as i64] != 0] {
            brick_hit[idx];
        };
    };

    // lost the ball
    if[ball_y > 160] {
        set lives = lives - 1;
        gba::set_target[LAYER];
        gba::number[212, 2, lives as u32, WHITE, BLACK];
        gba::set_target[0];
        hold_ball[];
    };
}

// bricks and the score line into the off-screen layer
func draw_layer[] {
    gba::set_target[LAYER];
    gba::clear[BLACK];
    limit[i = 0][i < 50][i += 1] {
        if[bricks[i] != 0] {
            expr col = (i as i32) % COLS;
            expr row = (i as i32) / COLS;
            rect[col * 24 + 1, GRID_TOP + row * 10, BRICK_W, BRICK_H, ROW0 + (row as u16)];
        };
    };
    gba::draw[4, 2, "SCORE", GREY, BLACK];
    gba::number[48, 2, score as u32, WHITE, BLACK];
    gba::draw[168, 2, "LIVES", GREY, BLACK];
    gba::number[212, 2, lives as u32, WHITE, BLACK];
    gba::set_target[0];
    set dirty = 0;
}

func render[] {
    if[dirty != 0] {
        draw_layer[];
    };
    gba::copy32[gba::back_page[], LAYER, 9600];
    rect[paddle_x, PADDLE_Y, PADDLE_W, PADDLE_H, WHITE];
    rect[ball_x, ball_y, BALL, BALL, WHITE];
    gba::flip[];
}

// the end screen: win or lose, START to play again
func game_over[won: i32] {
    gba::clear[BLACK];
    if[won == 1] {
        gba::draw[88, 56, "YOU WIN!", WHITE, BLACK];
    } else {
        gba::draw[80, 56, "GAME OVER", WHITE, BLACK];
    };
    gba::draw[88, 72, "SCORE", GREY, BLACK];
    gba::number[136, 72, score as u32, WHITE, BLACK];
    gba::draw[72, 96, "PRESS START", GREY, BLACK];
    gba::flip[];
    mut prev: u16 = gba::held[];
    limit {
        gba::wait_vblank[];
        expr now = gba::held[];
        if[(gba::pressed[now, prev] & gba::KEY_START) != 0] {
            return;
        };
        set prev = now;
    };
}

func main[] {
    gba::mode4[];
    gba::set_color[BLACK, gba::rgb[0, 0, 0]];
    gba::set_color[WHITE, gba::rgb[31, 31, 31]];
    gba::set_color[GREY, gba::rgb[12, 12, 12]];
    gba::set_color[3, gba::rgb[31, 5, 5]];
    gba::set_color[4, gba::rgb[31, 18, 3]];
    gba::set_color[5, gba::rgb[31, 29, 4]];
    gba::set_color[6, gba::rgb[5, 28, 6]];
    gba::set_color[7, gba::rgb[6, 14, 31]];
    new_game[];
    limit {
        advance[gba::held[]];
        if[left == 0] {
            game_over[1];
            new_game[];
        } elif[lives == 0] {
            game_over[0];
            new_game[];
        };
        render[];
        set rounds = rounds + 1;
        expr now   = gba::frames[];
        if[now - last_frame > 1] {
            set dropped    = dropped + 1;
            set slow_frame = rounds;
        };
        set last_frame = now;
    };
}
