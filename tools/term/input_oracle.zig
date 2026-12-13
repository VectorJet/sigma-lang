// Built by tools/term/gen_input_vectors.sigs against a copy of opentui's
// packages/native/src/input-parser.zig (opentui) whose two utf8.zig
// imports are inlined.
// Differential oracle: opentui's input parser over lines of
//   <expect bits> <step> <step> ...   step = hex bytes, or T (100 ms pass, then an empty feed)
// printing one line per input: events " | "-separated as
//   kind,action,mods,flags,code,base,x,y,rawhex,texthex   (paste records joined)
const std = @import("std");
const ip = @import("input-parser.zig");

var events: [64]ip.Event = undefined;
var payload: [64 * 1024]u8 = undefined;

const Got = struct { kind: u8, action: u8, mods: u8, flags: u8, code: u32, base: u32, x: u16, y: u16, raw: std.ArrayList(u8), text: std.ArrayList(u8) };

pub fn main(init: std.process.Init) !void {
    // per-line lists are never freed: a short-lived process
    const gpa = std.heap.page_allocator;
    const io = init.io;
    var in_buf: [1 << 16]u8 = undefined;
    var reader = std.Io.File.stdin().reader(io, &in_buf);
    var out_buf: [1 << 16]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &out_buf);
    const out = &writer.interface;
    while (try reader.interface.takeDelimiter('\n')) |line| {
        var parser: ip.InputParser = .{};
        var got: std.ArrayList(Got) = .empty;
        var now: u64 = 1_000_000_000;
        var it = std.mem.tokenizeScalar(u8, line, ' ');
        const bits = try std.fmt.parseInt(u8, it.next().?, 10);
        parser.setExpectations(@bitCast(bits));
        while (it.next()) |step| {
            var bytes: std.ArrayList(u8) = .empty;
            if (std.mem.eql(u8, step, "T")) {
                now += 100 * std.time.ns_per_ms;
            } else {
                var i: usize = 0;
                while (i + 1 < step.len) : (i += 2) try bytes.append(gpa, try std.fmt.parseInt(u8, step[i .. i + 2], 16));
            }
            var rest: []const u8 = bytes.items;
            while (true) {
                var sink: ip.Sink = .{ .events = &events, .payload = &payload };
                const n = parser.feed(rest, now, &sink);
                for (sink.events[0..sink.count]) |r| {
                    const text = sink.text(r);
                    if (r.kind == 3 and got.items.len > 0) {
                        const last = &got.items[got.items.len - 1];
                        if (last.kind == 3 and last.flags & ip.flags.paste_end == 0) {
                            try last.text.appendSlice(gpa, text);
                            last.flags |= r.flags;
                            continue;
                        }
                    }
                    var raw: std.ArrayList(u8) = .empty;
                    try raw.appendSlice(gpa, sink.raw(r));
                    var t: std.ArrayList(u8) = .empty;
                    try t.appendSlice(gpa, text);
                    try got.append(gpa, .{ .kind = r.kind, .action = r.action, .mods = r.modifiers, .flags = r.flags, .code = r.code, .base = r.base_code, .x = r.x, .y = r.y, .raw = raw, .text = t });
                }
                rest = rest[n..];
                if (rest.len == 0) break;
            }
        }
        for (got.items, 0..) |g, i| {
            if (i > 0) try out.writeAll(" | ");
            try out.print("{d},{d},{d},{d},{d},{d},{d},{d},", .{ g.kind, g.action, g.mods, g.flags, g.code, g.base, g.x, g.y });
            for (g.raw.items) |b| try out.print("{x:0>2}", .{b});
            try out.writeAll(",");
            for (g.text.items) |b| try out.print("{x:0>2}", .{b});
        }
        try out.writeAll("\n");
    }
    try out.flush();
}
