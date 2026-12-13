/*
 * Pong for the Game Boy Advance, written in Sigma. The paddles and the ball are
 * hardware sprites over a mode-4 background that only changes when the score does. You are the left paddle
 * (D-pad up/down); the right paddle is a simple AI. First to 5 wins, then the
 * screen shows the result and START plays again. Scores are the numbers in the
 * top corners. Build: tools/gba/build_rom.sh examples/gba/pong.sig pong.gba
 */

use[gba];

const PADDLE_H: i32 = 24;
const PADDLE_W: i32 = 4;
const BALL: i32     = 4;
const LEFT_X: i32   = 6;
const RIGHT_X: i32  = 230;
const WIN: i32      = 5;

// palette indices
const BLACK: u16 = 0;
const WHITE: u16 = 1;
const RED: u16   = 2;
const GREEN: u16 = 3;
const GREY: u16  = 4;

mut ball_x: i32     = 0;
mut ball_y: i32     = 0;
mut vel_x: i32      = 0;
mut vel_y: i32      = 0;
mut left_y: i32     = 0;
mut right_y: i32    = 0;
mut score_me: i32   = 0;
mut score_ai: i32   = 0;
mut seed: u32       = 12345;
mut started: i32    = 0;
mut rounds: u32     = 0; // frames played
mut dropped: u32    = 0; // frames that took more than one vblank (after the first)
mut last_frame: u32 = 0;

// linear congruential generator (wrapping arithmetic): good enough for serve angles
func rand[] return[u32] {
    set seed = seed *% 1664525 +% 1013904223;
    return seed >> 16;
}

func rect[x: i32, y: i32, w: i32, h: i32, c: u16] {
    gba::fill_rect[x as u32, y as u32, w as u32, h as u32, c];
}

func serve[dir: i32] {
    set ball_x = 118;
    set ball_y = 78;
    set vel_x  = 2 * dir;
    set vel_y  = (rand[] % 5) as i32 - 2;
    if[vel_y == 0] {
        set vel_y = 1;
    };
}

func new_game[] {
    set score_me = 0;
    set score_ai = 0;
    set left_y   = 68;
    set right_y  = 68;
    serve[1];
}

// the ball got past a paddle (a named function so a debugger can stop here)
func point_scored[to_me: i32] {
    if[to_me == 1] {
        set score_me = score_me + 1;
        serve[-1];
    } else {
        set score_ai = score_ai + 1;
        serve[1];
    };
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

// deflect off a paddle: the farther from its centre, the steeper
func bounce[paddle_y: i32] {
    expr off  = (ball_y + 2) - (paddle_y + PADDLE_H / 2);
    set vel_x = 0 - vel_x;
    set vel_y = clamp[off / 4, -3, 3];
    if[vel_y == 0] {
        set vel_y = 1;
    };
}

// advance the game one frame given the buttons held
func advance[keys: u16] {
    if[(keys & gba::KEY_UP) != 0] {
        set left_y = clamp[left_y - 3, 0, 160 - PADDLE_H];
    };
    if[(keys & gba::KEY_DOWN) != 0] {
        set left_y = clamp[left_y + 3, 0, 160 - PADDLE_H];
    };
    // the AI chases the ball, a little slower than the ball can move
    expr target = ball_y + 2 - PADDLE_H / 2;
    if[target < right_y - 2] {
        set right_y = clamp[right_y - 2, 0, 160 - PADDLE_H];
    } elif[target > right_y + 2] {
        set right_y = clamp[right_y + 2, 0, 160 - PADDLE_H];
    };

    set ball_x = ball_x + vel_x;
    set ball_y = ball_y + vel_y;
    if[ball_y < 0] {
        set ball_y = 0;
        set vel_y  = 0 - vel_y;
    };
    if[ball_y > 160 - BALL] {
        set ball_y = 160 - BALL;
        set vel_y  = 0 - vel_y;
    };
    if[vel_x < 0 && ball_x <= LEFT_X + PADDLE_W && ball_x >= LEFT_X - 2 && ball_y + BALL > left_y && ball_y < left_y + PADDLE_H] {
        set ball_x = LEFT_X + PADDLE_W;
        bounce[left_y];
    } elif[vel_x > 0 && ball_x + BALL >= RIGHT_X && ball_x + BALL <= RIGHT_X + 2 && ball_y + BALL > right_y && ball_y < right_y + PADDLE_H] {
        set ball_x = RIGHT_X - BALL;
        bounce[right_y];
    } elif[ball_x < 0] {
        point_scored[0];
    } elif[ball_x > 240 - BALL] {
        point_scored[1];
    };
}

// sprite numbers and tiles (4-bit tiles at 512..: ball 512, paddle 513..516)
const S_BALL: u32   = 0;
const S_LEFT: u32   = 1;
const S_RIGHT: u32  = 2;
const T_BALL: u32   = 512;
const T_PADDLE: u32 = 513;

// the score line, drawn into page 0 (the page on screen: nothing is flipped)
func draw_scores[] {
    gba::set_target[gba::VRAM];
    gba::number[8, 2, score_me as u32, GREEN, BLACK];
    gba::number[224, 2, score_ai as u32, RED, BLACK];
    gba::draw[96, 2, "FIRST TO 5", GREY, BLACK];
    gba::set_target[0];
}

// a 4 wide, 24 tall paddle in an 8x32 sprite, a 4x4 ball in an 8x8 one
func make_sprites[] {
    gba::obj_color[1, gba::rgb[31, 31, 31]];
    gba::obj_color[2, gba::rgb[4, 31, 4]];
    gba::obj_color[3, gba::rgb[31, 4, 4]];
    limit[r = 0][r < 8][r += 1] {
        if[r < 4] {
            gba::tile_row[T_BALL, r as u32, 4369];
        } else {
            gba::tile_row[T_BALL, r as u32, 0];
        };
    };
    // paddles: the left one green (colour 2), the right one red (colour 3)
    limit[t = 0][t < 4][t += 1] {
        limit[r = 0][r < 8][r += 1] {
            if[t < 3] {
                gba::tile_row[T_PADDLE + (t as u32), r as u32, 8738];
                gba::tile_row[T_PADDLE + 4 + (t as u32), r as u32, 13107];
            } else {
                gba::tile_row[T_PADDLE + (t as u32), r as u32, 0];
                gba::tile_row[T_PADDLE + 4 + (t as u32), r as u32, 0];
            };
        };
    };
}

// one frame: wait for the blank, then move the three sprites (OAM is only
// safe to write now)
func render[] {
    gba::wait_vblank[];
    gba::move_to[S_BALL, ball_x as u32, ball_y as u32];
    gba::move_to[S_LEFT, LEFT_X as u32, left_y as u32];
    gba::move_to[S_RIGHT, RIGHT_X as u32, right_y as u32];
}

func game_over[me_won: i32] {
    mut c: u16 = RED;
    if[me_won == 1] {
        set c = GREEN;
    };
    gba::wait_vblank[];
    gba::hide_all[];
    gba::set_target[gba::VRAM];
    gba::clear[c];
    if[me_won == 1] {
        gba::draw[88, 64, "YOU WIN!", WHITE, c];
    } else {
        gba::draw[80, 64, "YOU LOSE...", WHITE, c];
    };
    gba::draw[72, 88, "PRESS START", WHITE, c];
    gba::set_target[0];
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

// a fresh screen for the next game: background, scores, sprites
func start_screen[] {
    gba::wait_vblank[];
    gba::set_target[gba::VRAM];
    gba::clear[BLACK];
    gba::set_target[0];
    draw_scores[];
    gba::place[S_BALL, 0, 0, gba::SQUARE, 0, T_BALL];
    gba::place[S_LEFT, 0, 0, gba::TALL, 1, T_PADDLE];
    gba::place[S_RIGHT, 0, 0, gba::TALL, 1, T_PADDLE + 4];
}

func main[] {
    gba::mode4[];
    gba::objects[true];
    gba::set_color[BLACK, gba::rgb[0, 0, 0]];
    gba::set_color[WHITE, gba::rgb[31, 31, 31]];
    gba::set_color[RED, gba::rgb[31, 4, 4]];
    gba::set_color[GREEN, gba::rgb[4, 31, 4]];
    gba::set_color[GREY, gba::rgb[10, 10, 10]];
    gba::hide_all[];
    make_sprites[];
    new_game[];
    start_screen[];
    limit {
        mut before_me: i32 = score_me;
        mut before_ai: i32 = score_ai;
        advance[gba::held[]];
        if[score_me >= WIN] {
            game_over[1];
            new_game[];
            start_screen[];
        } elif[score_ai >= WIN] {
            game_over[0];
            new_game[];
            start_screen[];
        } elif[score_me != before_me || score_ai != before_ai] {
            draw_scores[];
        };
        render[];
        set rounds = rounds + 1;
        expr now   = gba::frames[];
        if[rounds > 1 && now - last_frame > 1] {
            set dropped = dropped + 1;
        };
        set last_frame = now;
    };
}
