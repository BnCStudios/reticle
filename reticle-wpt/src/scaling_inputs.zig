//! Inputs of any size for the scaling benchmark. The same size always gives the same bytes.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Bytes = std.ArrayList(u8);

/// Deflate codes that a match of 258 zeros needs two bits for, close to the best ratio there is.
const ZeroStream = struct {
    out: *Bytes,
    a: Allocator,
    pending: u64 = 0,
    count: u6 = 0,

    fn put(self: *ZeroStream, value: u64, len: u6) !void {
        self.pending |= value << self.count;
        self.count += len;
        while (self.count >= 8) : (self.count -= 8) {
            try self.out.append(self.a, @truncate(self.pending));
            self.pending >>= 8;
        }
    }
};

/// A zlib stream of `len` zeros.
pub fn zeroZlib(a: Allocator, len: u64) ![]u8 {
    var out: Bytes = .empty;
    try out.appendSlice(a, &.{ 0x78, 0xda });
    var bits: ZeroStream = .{ .out = &out, .a = a };
    // One last block with codes of its own: 286 for literals and lengths, one for distances.
    try bits.put(0b101, 3);
    try bits.put(286 - 257, 5);
    try bits.put(0, 5);
    // The lengths of the codes for code lengths, in the order that the format wants: 18 takes one
    // bit, 1 and 2 take two.
    try bits.put(18 - 4, 4);
    for ([18]u3{ 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 2 }) |code_len| try bits.put(code_len, 3);
    const one = 0b01;
    const two = 0b11;
    const Zeros = struct {
        fn put(to: *ZeroStream, n: u64) !void {
            try to.put(0, 1);
            try to.put(n - 11, 7);
        }
    };
    // The literal 0 and the end take two bits, the match of 258 one.
    try bits.put(two, 2);
    try Zeros.put(&bits, 138);
    try Zeros.put(&bits, 117);
    try bits.put(two, 2);
    try Zeros.put(&bits, 28);
    try bits.put(one, 2);
    try bits.put(one, 2);
    if (len > 0) {
        for (0..1 + (len - 1) % 258) |_| try bits.put(0b01, 2);
        for (0..(len - 1) / 258) |_| try bits.put(0, 2);
    }
    try bits.put(0b11, 2);
    if (bits.count > 0) try bits.put(0, 8 - bits.count);
    var adler: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler, @as(u32, @intCast(len % 65521)) << 16 | 1, .big);
    try out.appendSlice(a, &adler);
    return out.items;
}

fn pngChunk(a: Allocator, out: *Bytes, tag: *const [4]u8, data: []const u8) !void {
    var word: [4]u8 = undefined;
    std.mem.writeInt(u32, &word, @intCast(data.len), .big);
    try out.appendSlice(a, &word);
    const start = out.items.len;
    try out.appendSlice(a, tag);
    try out.appendSlice(a, data);
    std.mem.writeInt(u32, &word, std.hash.Crc32.hash(out.items[start..]), .big);
    try out.appendSlice(a, &word);
}

pub const Png = struct {
    side: u32,
    /// The zlib stream of the rows.
    stream: []const u8,
    /// Empty chunks, or one of `padding` bytes, that a decoder skips.
    empty_chunks: u64 = 0,
    padding: []const u8 = "",
};

/// A square RGBA picture.
pub fn png(a: Allocator, spec: Png) ![]u8 {
    var out: Bytes = .empty;
    try out.ensureTotalCapacity(a, spec.stream.len + spec.padding.len + spec.empty_chunks * 12 + 128);
    try out.appendSlice(a, &.{ 0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a });
    var header: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0 };
    std.mem.writeInt(u32, header[0..4], spec.side, .big);
    std.mem.writeInt(u32, header[4..8], spec.side, .big);
    try pngChunk(a, &out, "IHDR", &header);
    if (spec.padding.len > 0) try pngChunk(a, &out, "teSt", spec.padding);
    for (0..spec.empty_chunks) |_| try pngChunk(a, &out, "teSt", "");
    try pngChunk(a, &out, "IDAT", spec.stream);
    try pngChunk(a, &out, "IEND", "");
    return out.items;
}

/// How long the rows of a square RGBA picture are before they are compressed.
pub fn rowsLen(side: u64) u64 {
    return side * (1 + 4 * side);
}

/// A square picture whose stream is all zeros, which makes it transparent black.
pub fn zeroPng(a: Allocator, side: u32) ![]u8 {
    return png(a, .{ .side = side, .stream = try zeroZlib(a, rowsLen(side)) });
}

/// The stream of a picture with flat areas, slopes and grain, each pixel less the one before it.
pub fn pictureZlib(a: Allocator, side: u32) ![]u8 {
    var state: std.Random.DefaultPrng = .init(side);
    const random = state.random();
    var out: std.Io.Writer.Allocating = try .initCapacity(a, 1 << 16);
    var pack: std.compress.flate.Compress = try .init(&out.writer, try a.alloc(u8, std.compress.flate.max_window_len), .zlib, .level_1);
    const row = try a.alloc(u8, 1 + 4 * @as(usize, side));
    for (0..side) |y| {
        row[0] = 1;
        var left: [4]u8 = @splat(0);
        for (0..side) |x| {
            const base: u8 = @truncate(switch ((x / 32 + y / 32) % 4) {
                0 => 0x40,
                1 => x,
                2 => x + y,
                else => (y & 0xf8) + random.uintLessThan(u8, 8),
            });
            const pixel: [4]u8 = .{ base, base +% 16, base +% 48, 255 };
            for (row[1 + 4 * x ..][0..4], pixel, left) |*to, now, before| to.* = now -% before;
            left = pixel;
        }
        try pack.writer.writeAll(row);
    }
    try pack.finish();
    return out.written();
}

const JpegBits = struct {
    out: *Bytes,
    a: Allocator,
    pending: u32 = 0,
    count: u6 = 0,

    fn put(self: *JpegBits, value: u32, len: u5) !void {
        self.pending = self.pending << len | value;
        self.count += len;
        while (self.count >= 8) {
            self.count -= 8;
            const byte: u8 = @truncate(self.pending >> @intCast(self.count));
            try self.out.append(self.a, byte);
            if (byte == 0xff) try self.out.append(self.a, 0);
        }
    }

    /// The code of a category, then the bits that say which of its values it is.
    fn coefficient(self: *JpegBits, code: u32, size: u5, value: i32) !void {
        try self.put(code, 4);
        if (size > 0) try self.put(@intCast(if (value >= 0) value else value + (@as(i32, 1) << size) - 1), size);
    }
};

/// A square baseline picture with half as much color in both directions. It is made of random
/// coefficients instead of a picture that is transformed.
pub fn jpeg(a: Allocator, side: u16) ![]u8 {
    var out: Bytes = .empty;
    try out.appendSlice(a, &.{ 0xff, 0xd8, 0xff, 0xdb, 0, 67, 0 });
    try out.appendNTimes(a, 4, 64);
    const high: u8 = @intCast(side >> 8);
    const low: u8 = @truncate(side);
    try out.appendSlice(a, &.{ 0xff, 0xc0, 0, 17, 8, high, low, high, low, 3, 1, 0x22, 0, 2, 0x11, 0, 3, 0x11, 0 });
    // Codes of four bits. That of a DC category is its number, and that of an AC symbol its place.
    const counts = [_]u8{ 0, 0, 0, 7 } ++ @as([12]u8, @splat(0));
    try out.appendSlice(a, &([_]u8{ 0xff, 0xc4, 0, 26, 0x00 } ++ counts ++ [_]u8{ 0, 1, 2, 3, 4, 5, 6 }));
    try out.appendSlice(a, &([_]u8{ 0xff, 0xc4, 0, 26, 0x10 } ++ counts ++ [_]u8{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x11, 0x12 }));
    try out.appendSlice(a, &.{ 0xff, 0xda, 0, 12, 3, 1, 0, 2, 0, 3, 0, 0, 63, 0 });

    var state: std.Random.DefaultPrng = .init(side);
    const random = state.random();
    var bits: JpegBits = .{ .out = &out, .a = a };
    const across: usize = (@as(usize, side) + 15) / 16;
    var dc: [3]i32 = @splat(0);
    for (0..across * across) |_| for ([6]u2{ 0, 0, 0, 0, 1, 2 }) |component| {
        const level = random.intRangeAtMost(i32, -30, 30);
        const change = level - dc[component];
        dc[component] = level;
        const size: u5 = @intCast(32 - @clz(@abs(change)));
        try bits.coefficient(size, size, change);
        for (0..random.uintLessThan(usize, 12)) |_| {
            const code = random.intRangeAtMost(u32, 1, 6);
            const bits_of: u5 = @intCast(if (code < 5) code else code - 4);
            const value = random.intRangeAtMost(i32, @as(i32, 1) << (bits_of - 1), (@as(i32, 1) << bits_of) - 1);
            try bits.coefficient(code, bits_of, if (random.boolean()) value else -value);
        }
        try bits.put(0, 4);
    };
    if (bits.count > 0) {
        const left: u5 = @intCast(8 - bits.count);
        try bits.put((@as(u32, 1) << left) - 1, left);
    }
    try out.appendSlice(a, &.{ 0xff, 0xd9 });
    return out.items;
}

pub fn repeat(a: Allocator, before: []const u8, part: []const u8, count: u64, after: []const u8) ![]u8 {
    var out: Bytes = .empty;
    try out.ensureTotalCapacity(a, before.len + part.len * count + after.len);
    out.appendSliceAssumeCapacity(before);
    for (0..count) |_| out.appendSliceAssumeCapacity(part);
    out.appendSliceAssumeCapacity(after);
    return out.items;
}

/// Articles as a news site has them, with a node for every 50 bytes or so.
pub fn article(a: Allocator, len: u64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("<!doctype html><html><head><title>News</title></head><body><main>");
    var i: usize = 0;
    while (out.written().len < len) : (i += 1) {
        try w.print(
            "<article class=\"card c{d}\" id=\"a{d}\"><h2>Story {d}</h2><p>The council met on Tuesday to talk about the " ++
                "harbor, the two bridges &amp; the road between them. <a href=\"/story/{d}\">Nobody</a> could say when " ++
                "the work would end, and <em>most of those who came</em> left before the vote was taken. A second meeting is planned " ++
                "for the spring, when the reports on the tides, the traffic and the price of steel should be ready. Until then " ++
                "the old bridge stays open to people on foot and to bicycles, but not to cars, as it has been since last May.</p>" ++
                "<ul><li>First point of the evening, on the budget for the coming year and what is left of the last one" ++
                "<li>Second point, on the ferry and whether it should go on running through the winter</ul></article>\n",
            .{ i % 7, i, i, i },
        );
    }
    return out.written()[0..len];
}

/// Rules with one class each, or with selectors that have to look around.
pub fn rules(a: Allocator, count: u64, is_complex: bool) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    for (0..count) |i| {
        if (!is_complex) {
            try w.print(".c{d}{{color:#{x:0>6};margin:{d}px}}\n", .{ i % 5_000, i & 0xffffff, i % 32 });
        } else switch (i % 4) {
            0 => try w.print(":is(.c{d},.d) :not(.c{d}){{top:{d}px}}\n", .{ i % 50, i % 40, i % 99 }),
            1 => try w.print("li:nth-child({d}n+1):not(.c{d}){{left:{d}px}}\n", .{ i % 9 + 2, i % 50, i % 99 }),
            2 => try w.print("ul>:is(li,p):nth-last-child({d}){{width:{d}px}}\n", .{ i % 200, i % 99 }),
            else => try w.print(":not(:is(.c{d},.e))~.c{d}{{height:{d}px}}\n", .{ i % 50, i % 40, i % 99 }),
        }
    }
    return out.written();
}

/// `:root` rules with `count` custom properties, few enough in each for the limit of a rule.
pub fn rootProperties(a: Allocator, count: u64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    for (0..count) |i| {
        if (i % 200 == 0) try w.writeAll(if (i == 0) ":root{" else "}:root{");
        try w.print("--p{d}:{d}px;", .{ i, i % 100 });
    }
    try w.writeAll("}li{width:var(--p1);color:red}");
    return out.written();
}

/// Sections with flex boxes, grids and tables by turns, of about `count` elements and texts together.
pub fn page(a: Allocator, count: u64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("<!doctype html><html><head><style>.f{display:flex;gap:4px}.f>div{flex:1}" ++
        ".g{display:grid;grid-template-columns:repeat(4,1fr);gap:4px}.c{padding:2px;border:1px solid #ccc}" ++
        "table{width:100%}td{padding:1px}</style></head><body>");
    var made: u64 = 10;
    var i: u64 = 0;
    while (made < count) : (i += 1) switch (i % 3) {
        0, 1 => {
            try w.print("<div class={s}>", .{if (i % 3 == 0) "f" else "g"});
            for (0..8) |k| try w.print("<div class=c>Item {d}</div>", .{k});
            try w.writeAll("</div>");
            made += 17;
        },
        else => {
            try w.writeAll("<table><tbody>");
            for (0..2) |_| {
                try w.writeAll("<tr>");
                for (0..4) |k| try w.print("<td>Cell {d}</td>", .{k});
                try w.writeAll("</tr>");
            }
            try w.writeAll("</tbody></table>");
            made += 20;
        },
    };
    return out.written();
}

/// Boxes on top of each other that each need a group of their own.
pub fn layers(a: Allocator, count: u64) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll("<!doctype html><style>div{position:absolute;width:300px;height:200px;opacity:.6;" ++
        "border-radius:16px;box-shadow:0 4px 12px rgba(0,0,0,.4)}</style><body>");
    for (0..count) |i| try w.print("<div style=\"left:{d}px;top:{d}px;background:#{x:0>6}\"></div>", .{ i * 7 % 900, i * 13 % 500, i * 40503 & 0xffffff });
    return out.written();
}
