// unpack gz|gz4k|zst|zst4k FILE SIZE: see unpack.c. flate2 with its default
// backend (miniz_oxide) and ruzstd, both written in Rust.
use std::fs::File;
use std::io::{BufReader, Read};
use std::time::Instant;

fn drain(mut r: impl Read) -> usize {
    let (mut out, mut total) = ([0u8; 4096], 0);
    loop {
        match r.read(&mut out).unwrap() { 0 => return total, n => total += n }
    }
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let size: usize = a[3].parse().unwrap();
    let (t0, total);
    if a[1].ends_with("4k") {
        let f = File::open(&a[2]).unwrap();
        t0 = Instant::now();
        let f = BufReader::with_capacity(4096, f);
        total = if a[1] == "gz4k" { drain(flate2::bufread::GzDecoder::new(f)) }
                else { drain(ruzstd::decoding::StreamingDecoder::new(f).unwrap()) };
    } else {
        let src = std::fs::read(&a[2]).unwrap();
        let mut dst = vec![1u8; size];
        t0 = Instant::now();
        total = if a[1] == "gz" {
            let mut d = flate2::bufread::GzDecoder::new(&src[..]);
            d.read_exact(&mut dst).unwrap();
            assert_eq!(d.read(&mut [0]).unwrap(), 0);
            size
        } else {
            ruzstd::decoding::FrameDecoder::new().decode_all(&src, &mut dst).unwrap()
        };
    }
    println!("{} {}", t0.elapsed().as_nanos(), total);
    assert_eq!(total, size);
}
