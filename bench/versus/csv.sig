/*
 * csv own|std FILE — see csv.c. own is the parser the three languages share,
 * std is std::encoding::csv, a record at a time.
 */
use[std::io];
use[std::time];
use[std::script];
use[std::fs::file];
use[std::alloc::heap];
use[std::alloc::allocator];
use[std::encoding::csv];

const LF: u8    = 10;
const COMMA: u8 = 44;
const QUOTE: u8 = 34;

store reader {
    text:    slice[u8];
    mut pos: i64;
    mut len: i64;
    buf:     mut slice[u8];

    // the next field into buf; true when the record goes on
    op field[self: reader] return[bool] {
        expr p = self.text;
        expr n = p.len as i64;
        mut i  = self.pos;
        mut k  = 0;
        if[i < n && p[i] == QUOTE] {
            set i += 1;
            limit[i < n] {
                expr c = p[i];
                set i += 1;
                if[c == QUOTE] {
                    if[i >= n || p[i] != QUOTE] {
                        break;
                    };
                    set i += 1;
                };
                set self.buf[k] = c;
                set k += 1;
            };
        } else {
            limit[i < n && p[i] != COMMA && p[i] != LF] {
                set self.buf[k] = p[i];
                set k += 1;
                set i += 1;
            };
        };
        set self.len = k;
        expr more    = i < n && p[i] == COMMA;
        set self.pos = i + 1;
        return more;
    }

    op number[self: reader] return[i64] {
        mut v = 0;
        over[i = 0 until self.len] {
            expr c = self.buf[i];
            if[c < 48 || c > 57] {
                panic["not a digit"];
            };
            set v = v * 10 + ((c - 48) as i64);
        };
        return v;
    }
}

func number[s: str] return[i64] {
    mut v = 0;
    over[i = 0 until s.len] {
        expr c = s[i];
        if[c < 48 || c > 57] {
            panic["not a digit"];
        };
        set v = v * 10 + ((c - 48) as i64);
    };
    return v;
}

func main[] return[i64!_] {
    expr t0   = time::nanos[];
    expr text = file::load[script::arg[1]]?;
    mut region: array[i64, 50];
    over[i = 0 until 50] { set region[i] = 0; };
    mut records = 0;
    mut notes   = 0;
    if[script::arg[0] == "own"] {
        expr buf = allocator::alloc_slice[u8][heap::default_allocator[], 4096]?;
        mut r    = reader[text = text[..] as slice[u8], pos = 0, len = 0, buf = buf[..]];
        limit[r.field[]] {};
        limit[r.pos < (text.len as i64)] {
            mut v    = [0, 0, 0, 0, 0, 0];
            mut k    = 0;
            mut more = true;
            limit[more] {
                set more = r.field[];
                if[k == 0 || (k >= 2 && k <= 4)] {
                    set v[k] = r.number[];
                };
                if[k == 5] {
                    set notes += r.len;
                };
                set k += 1;
            };
            set region[v[2]] += v[3] * v[4];
            set records += 1;
        };
    } else {
        mut r = csv::records[heap::default_allocator[], text[..], COMMA];
        defer r.deinit[];
        r.next[]?;
        limit[r.next[]?] {
            number[r.field[0]];
            set region[number[r.field[2]]] += number[r.field[3]] * number[r.field[4]];
            set notes += r.field[5].len as i64;
            set records += 1;
        };
    };
    mut sum = 0;
    over[i = 0 until 50] { set sum += region[i] * (i + 1); };
    expr ns = time::nanos[] - t0;
    io::print[ns, " ", records, " ", sum, " ", notes, "\n"];
    return Ok[0];
}
