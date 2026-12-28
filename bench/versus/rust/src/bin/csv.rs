// csv own|std FILE: see csv.c. own is the parser the three languages share,
// std the csv crate (reused ByteRecord, its fastest documented form).
use std::time::Instant;

struct Reader<'a> { p: &'a [u8], pos: usize, buf: [u8; 4096], len: usize }

impl<'a> Reader<'a> {
    fn field(&mut self) -> bool {
        let p = self.p;
        let (mut i, mut k) = (self.pos, 0);
        if i < p.len() && p[i] == b'"' {
            i += 1;
            while i < p.len() {
                let c = p[i];
                i += 1;
                if c == b'"' {
                    if i < p.len() && p[i] == b'"' { i += 1 } else { break }
                }
                self.buf[k] = c;
                k += 1;
            }
        } else {
            while i < p.len() && p[i] != b',' && p[i] != b'\n' {
                self.buf[k] = p[i];
                k += 1;
                i += 1;
            }
        }
        self.len = k;
        let more = i < p.len() && p[i] == b',';
        self.pos = i + 1;
        more
    }
}

fn number(s: &[u8]) -> i64 {
    let mut v = 0i64;
    for &c in s {
        assert!(c.is_ascii_digit());
        v = v * 10 + (c - b'0') as i64;
    }
    v
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let t0 = Instant::now();
    let data = std::fs::read(&a[2]).unwrap();
    let mut region = [0i64; 50];
    let (mut records, mut notes) = (0i64, 0i64);
    if a[1] == "own" {
        let mut r = Reader { p: &data, pos: 0, buf: [0; 4096], len: 0 };
        while r.field() {}
        while r.pos < data.len() {
            let mut v = [0i64; 6];
            let mut k = 0;
            loop {
                let more = r.field();
                if k == 0 || (2..=4).contains(&k) { v[k] = number(&r.buf[..r.len]) }
                if k == 5 { notes += r.len as i64 }
                k += 1;
                if !more { break }
            }
            region[v[2] as usize] += v[3] * v[4];
            records += 1;
        }
    } else {
        let mut r = csv::Reader::from_reader(&data[..]);
        let mut rec = csv::ByteRecord::new();
        while r.read_byte_record(&mut rec).unwrap() {
            number(&rec[0]);
            region[number(&rec[2]) as usize] += number(&rec[3]) * number(&rec[4]);
            notes += rec[5].len() as i64;
            records += 1;
        }
    }
    let sum: i64 = region.iter().zip(1..).map(|(r, i)| r * i).sum();
    println!("{} {} {} {}", t0.elapsed().as_nanos(), records, sum, notes);
}
