const std = @import("std");
const paired = @import("paired");

const testing = std.testing;
const judge = paired.judge;
const report = paired.report;
const Session = paired.session.Session;

/// Peer whose bytes are written in advance.
const Script = struct {
    incoming: []const u8,
    chunk: usize = 7,
    sent: std.ArrayList(u8) = .empty,

    fn link(self: *Script) paired.session.Link {
        return .{ .ctx = self, .sendFn = send, .recvFn = recv };
    }

    fn send(ctx: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *Script = @ptrCast(@alignCast(ctx));
        try self.sent.appendSlice(testing.allocator, bytes);
    }

    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Script = @ptrCast(@alignCast(ctx));
        const n = @min(self.chunk, @min(buf.len, self.incoming.len));
        @memcpy(buf[0..n], self.incoming[0..n]);
        self.incoming = self.incoming[n..];
        return n;
    }
};

test "messages end at NUL, not at newlines" {
    var splitter: paired.frame.Splitter = .{ .gpa = testing.allocator };
    defer splitter.deinit();
    const wire = "{\n  \"id\": 1\n}\x00{\"id\":2}\x00{\"id\"";
    var seen: std.ArrayList(u8) = .empty;
    defer seen.deinit(testing.allocator);
    for (wire) |byte| {
        try splitter.push(&.{byte});
        while (try splitter.next()) |message| {
            try seen.append(testing.allocator, '<');
            try seen.appendSlice(testing.allocator, message);
            try seen.append(testing.allocator, '>');
        }
    }
    try testing.expectEqualStrings("<{\n  \"id\": 1\n}><{\"id\":2}>", seen.items);
    try testing.expect(splitter.hasPartial());
}

test "several messages in one read and the size limit" {
    var splitter: paired.frame.Splitter = .{ .gpa = testing.allocator, .max_frame_bytes = 4 };
    defer splitter.deinit();
    try splitter.push("a\x00bcde\x00\x00f");
    try testing.expectEqualStrings("a", (try splitter.next()).?);
    try testing.expectEqualStrings("bcde", (try splitter.next()).?);
    try testing.expectEqualStrings("", (try splitter.next()).?);
    try testing.expectEqual(null, try splitter.next());
    try splitter.push("ghij");
    try testing.expectError(error.FrameTooLarge, splitter.next());
}

test "replies are matched by ID when they arrive out of order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var script: Script = .{ .incoming = "{\"id\":3,\"result\":{\"v\":\"three\"}}\x00" ++
        "{\"method\":\"DOM.documentUpdated\",\"params\":{}}\x00" ++
        "{\"id\":1,\"result\":{\n\"v\":\"one\"}}\x00" ++
        "{\"id\":2,\"error\":{\"code\":-32601,\"message\":\"no\"}}\x00" };
    defer script.sent.deinit(testing.allocator);
    var s: Session = .init(arena.allocator(), script.link());
    s.session_id = "S";
    const first = try s.send("A.a", .{ .x = 1 });
    const second = try s.send("B.b", paired.session.NoParams{});
    const third = try s.send("C.c", paired.session.NoParams{});

    const one = try s.wait(first);
    try testing.expectEqualStrings("one", paired.session.stringAt(one.result, &.{"v"}).?);
    const two = try s.wait(second);
    try testing.expectEqual(paired.session.method_not_found, two.failure.code);
    const three = try s.wait(third);
    try testing.expectEqualStrings("three", paired.session.stringAt(three.result, &.{"v"}).?);

    try testing.expectEqualStrings("{\"id\":1,\"method\":\"A.a\",\"params\":{\"x\":1},\"sessionId\":\"S\"}\x00" ++
        "{\"id\":2,\"method\":\"B.b\",\"params\":{},\"sessionId\":\"S\"}\x00" ++
        "{\"id\":3,\"method\":\"C.c\",\"params\":{},\"sessionId\":\"S\"}\x00", script.sent.items);
    try testing.expectError(error.UnknownRequest, s.wait(first));
}

test "protocol violations are errors, not answers" {
    const cases = [_]struct { []const u8, anyerror }{
        .{ "{\"id\":9,\"result\":{}}\x00", error.UnexpectedReply },
        .{ "{\"id\":1}\x00", error.MalformedMessage },
        .{ "{\"id\":\"1\",\"result\":{}}\x00", error.MalformedMessage },
        .{ "[]\x00", error.MalformedMessage },
        .{ "{\"id\":1,\"result\":{}}", error.PeerClosed },
        .{ "", error.PeerClosed },
    };
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var script: Script = .{ .incoming = case[0] };
        defer script.sent.deinit(testing.allocator);
        var s: Session = .init(arena.allocator(), script.link());
        try testing.expectError(case[1], s.call("A.a", paired.session.NoParams{}));
    }
}

test "only the pinned headless-shell is accepted" {
    try paired.chrome.requirePinned("HeadlessChrome/158.0.8127.107");
    for ([_][]const u8{
        "Chrome/158.0.8127.107",
        "HeadlessChrome/158.0.8127.108",
        "HeadlessChrome/158.0.8127.10",
        "HeadlessChrome/158.0.8127.1070",
        "HeadlessChrome/157.0.8127.107",
        "Chromium/158.0.8127.107",
        "158.0.8127.107",
        "",
    }) |product| try testing.expectError(error.WrongChromeVersion, paired.chrome.requirePinned(product));
}

test "a blocked sandbox is named and never disabled" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const blocked = try paired.chrome.explainLaunchFailure(a, "FATAL: No usable sandbox! If you", "1\n", "PeerClosed");
    try testing.expect(std.mem.indexOf(u8, blocked, "kernel.apparmor_restrict_unprivileged_userns=1") != null);
    const other = try paired.chrome.explainLaunchFailure(a, "No usable sandbox!", null, "PeerClosed");
    try testing.expect(std.mem.indexOf(u8, other, "is absent") != null);
    const crash = try paired.chrome.explainLaunchFailure(a, "missing library\n", "1", "PeerClosed");
    try testing.expectEqualStrings("Chrome did not start (PeerClosed): missing library", crash);
    for (paired.chrome.flags) |flag| try testing.expect(std.mem.indexOf(u8, flag, "sandbox") == null);
}

const red = [4]u8{ 255, 0, 0, 255 };
const near_red = [4]u8{ 252, 0, 0, 255 };
const box_a: judge.BoxRow = .{ .id = "a", .quads = @splat(.{ 0, 0, 10, 0, 10, 5, 0, 5 }) };

const samples = [_]judge.Evidence{
    .{ .dom = "#document\n html\n" },
    .{ .style = &.{.{ .id = "a", .property = "width", .value = "10px" }} },
    .{ .box = &.{box_a} },
    .{ .pixels = .{ .width = 1, .height = 1, .rgba = &red } },
};

test "one-sided results are never equal or paired" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const unsupported: judge.Evidence = .{ .unsupported = "X.y: Method not found" };
    const failed: judge.Evidence = .{ .failed = "PeerClosed" };
    for (samples) |sample| {
        try testing.expectEqual(.equal, (try judge.judge(a, sample, sample)).status);
        for ([_]judge.Evidence{ unsupported, sample }, [_]judge.Evidence{ sample, unsupported }) |c, z| {
            const verdict = try judge.judge(a, c, z);
            try testing.expectEqual(.unsupported, verdict.status);
            try testing.expect(!verdict.status.isPaired());
        }
        for ([_]judge.Evidence{ failed, sample }, [_]judge.Evidence{ sample, failed }) |c, z| {
            const verdict = try judge.judge(a, c, z);
            try testing.expectEqual(.@"error", verdict.status);
            try testing.expect(!verdict.status.isPaired());
        }
    }
    try testing.expectEqual(.unsupported, (try judge.judge(a, unsupported, unsupported)).status);
    try testing.expectEqual(.@"error", (try judge.judge(a, unsupported, failed)).status);
    try testing.expectEqual(.@"error", (try judge.judge(a, samples[0], samples[1])).status);
    try testing.expectEqual(null, unsupported.sha256());
    try testing.expectEqual(null, failed.sha256());
}

test "style comparison separates wrong values from missing ones" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const full: judge.Evidence = .{ .style = &.{
        .{ .id = "a", .property = "width", .value = "10px" },
        .{ .id = "a", .property = "display", .value = "block" },
    } };
    const missing: judge.Evidence = .{ .style = &.{
        .{ .id = "a", .property = "width", .value = "10px" },
        .{ .id = "a", .property = "display", .value = "" },
    } };
    const wrong: judge.Evidence = .{ .style = &.{
        .{ .id = "a", .property = "width", .value = "50%" },
        .{ .id = "a", .property = "display", .value = "" },
    } };
    const gap = try judge.judge(a, full, missing);
    try testing.expectEqual(.unsupported, gap.status);
    try testing.expectEqualStrings("#a display: no value from zig", gap.detail);
    try testing.expectEqual(.unsupported, (try judge.judge(a, missing, missing)).status);
    const mixed = try judge.judge(a, full, wrong);
    try testing.expectEqual(.unsupported, mixed.status);
    try testing.expectEqualStrings("#a display: no value from zig; #a width: chrome [10px] zig [50%]", mixed.detail);
    const bad = try judge.judge(a, .{ .style = full.style[0..1] }, .{ .style = wrong.style[0..1] });
    try testing.expectEqual(.different, bad.status);
    try testing.expectEqualStrings("#a width: chrome [10px] zig [50%]", bad.detail);
    try testing.expectEqual(.@"error", (try judge.judge(a, .{ .style = &.{} }, .{ .style = &.{} })).status);
}

test "box comparison ignores only differences below one layout unit" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]f64{ 1.0 / 128.0, 1.0 / 64.0, std.math.nan(f64) }, [_]judge.Status{ .equal, .different, .different }) |offset, status| {
        var moved = box_a;
        moved.quads[3][6] += offset;
        const verdict = try judge.judge(a, .{ .box = &.{box_a} }, .{ .box = &.{moved} });
        try testing.expectEqual(status, verdict.status);
        if (status == .different) try testing.expect(std.mem.startsWith(u8, verdict.detail, "#a content: "));
    }
}

test "pixel comparison is exact" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const left: judge.Evidence = .{ .pixels = .{ .width = 2, .height = 1, .rgba = &(red ++ red) } };
    const right: judge.Evidence = .{ .pixels = .{ .width = 2, .height = 1, .rgba = &(red ++ near_red) } };
    const tall: judge.Evidence = .{ .pixels = .{ .width = 1, .height = 2, .rgba = &(red ++ red) } };
    const verdict = try judge.judge(a, left, right);
    try testing.expectEqual(.different, verdict.status);
    try testing.expect(std.mem.startsWith(u8, verdict.detail, "1 of 2 pixels, max channel delta 3, first at (1,0)"));
    try testing.expectEqual(.different, (try judge.judge(a, left, tall)).status);
}

fn exampleReport(records: []const report.SliceRecord) report.Report {
    const exe: report.Executable = .{ .product = "p", .sha256 = @splat('0'), .flags = &.{"--flag"} };
    var engine = exe;
    engine.optimize = "ReleaseSafe";
    return .{
        .chrome = exe,
        .zig = engine,
        .machine = .{ .host = "h", .os = "o", .arch = "a", .cpu = "c", .logical_cpus = 1, .load_before = "0", .load_after = "0" },
        .viewport = .{ 1, 1 },
        .records = records,
    };
}

test "timings are raw, diagnostic and never a ratio" {
    for (std.enums.values(judge.Status)) |status| {
        const records = [_]report.SliceRecord{.{ .page = "p", .slice = .dom, .status = status, .chrome_ns = 300, .zig_ns = 100 }};
        var out: std.Io.Writer.Allocating = .init(testing.allocator);
        defer out.deinit();
        try exampleReport(&records).write(&out.writer);

        const parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, out.written(), .{});
        defer parsed.deinit();
        const slice = parsed.value.object.get("slices").?.array.items[0].object;
        try testing.expectEqualStrings(@tagName(status), slice.get("status").?.string);
        const timing = slice.get("timing").?.object;
        try testing.expect(timing.get("diagnostic").?.bool);
        try testing.expectEqual(300, timing.get("chrome_ns").?.integer);
        try testing.expectEqual(100, timing.get("zig_ns").?.integer);
        try testing.expectEqual(3, timing.count());
        try testing.expect(std.mem.indexOf(u8, out.written(), "ratio") == null);
        try testing.expectEqualStrings("ReleaseSafe", parsed.value.object.get("zig").?.object.get("optimize").?.string);
        try testing.expect(!parsed.value.object.get("chrome").?.object.contains("optimize"));
    }
}

const paired_record: report.SliceRecord = .{ .page = "p", .slice = .dom, .status = .equal, .chrome_evidence = @splat('a'), .zig_evidence = @splat('a') };

test "a run without one of the browsers fails and has no correctness hash" {
    const usable = exampleReport(&.{paired_record});
    try testing.expectEqual(null, usable.failure());
    try testing.expect(usable.correctnessHash() != null);

    var no_chrome = usable;
    no_chrome.chrome_problem = "no sandbox";
    var no_zig = usable;
    no_zig.zig_problem = "did not start";
    var silent_zig = paired_record;
    silent_zig.status = .@"error";
    silent_zig.zig_evidence = null;
    const silent = "zig returned no evidence for any page";
    for (
        [_]report.Report{ no_chrome, no_zig, exampleReport(&.{ silent_zig, silent_zig }) },
        [_][]const u8{ "chrome_problem", "zig_problem", "zig_problem" },
        [_][]const u8{ "no sandbox", "did not start", silent },
    ) |broken, member, reason| {
        try testing.expectEqual(null, broken.correctnessHash());
        try testing.expectEqualStrings(reason, broken.failure() orelse return error.NotReported);
        var out: std.Io.Writer.Allocating = .init(testing.allocator);
        defer out.deinit();
        try broken.write(&out.writer);
        const parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, out.written(), .{});
        defer parsed.deinit();
        try testing.expectEqualStrings(reason, parsed.value.object.get(member).?.string);
        try testing.expect(parsed.value.object.get("correctness_sha256").? == .null);
        try testing.expect(!parsed.value.object.get("complete").?.bool);
        try testing.expectEqualStrings(reason, parsed.value.object.get("failure").?.string);
    }
    // One lost page is an error slice, not a broken run.
    try testing.expectEqual(null, exampleReport(&.{ paired_record, silent_zig }).failure());
}

test "an altered page must differ in its DOM" {
    var records = [_]report.SliceRecord{ paired_record, paired_record, paired_record };
    records[1].slice = .pixels;
    records[2].page = "other";
    var altered = exampleReport(&records);
    altered.altered_zig_page = "p";
    try testing.expect(altered.failure() != null);
    records[1].status = .different;
    records[2].status = .different;
    try testing.expect(altered.failure() != null);
    records[0].status = .different;
    try testing.expectEqual(null, altered.failure());
    records[0].status = .@"error";
    try testing.expect(altered.failure() != null);
}

test "counts keep the four statuses apart" {
    var records: [5]report.SliceRecord = undefined;
    for (&records, [_]judge.Status{ .equal, .different, .unsupported, .@"error", .different }) |*r, status| {
        r.* = .{ .page = "p", .slice = .box, .status = status };
    }
    const counts: report.Counts = .of(&records, null);
    try testing.expectEqual(report.Counts{ .equal = 1, .different = 2, .unsupported = 1, .@"error" = 1 }, counts);
    try testing.expectEqual(3, counts.paired());
    try testing.expectEqual(report.Counts{}, report.Counts.of(&records, .dom));
}

test "correctness hash follows results and ignores timing" {
    const base: report.SliceRecord = .{ .page = "p", .slice = .dom, .status = .equal, .chrome_evidence = @splat('a'), .zig_evidence = @splat('a'), .zig_ns = 5 };
    const hash = exampleReport(&.{base}).correctnessHash().?;
    var slower = base;
    slower.zig_ns = 900;
    try testing.expectEqual(hash, exampleReport(&.{slower}).correctnessHash().?);
    var changed = base;
    changed.status = .different;
    try testing.expect(!std.meta.eql(hash, exampleReport(&.{changed}).correctnessHash().?));
    changed = base;
    changed.zig_evidence = @splat('b');
    try testing.expect(!std.meta.eql(hash, exampleReport(&.{changed}).correctnessHash().?));
    try testing.expectEqual(exampleReport(&.{base}).evidenceHash(.chrome), exampleReport(&.{changed}).evidenceHash(.chrome));
}

fn appendChunk(out: *std.ArrayList(u8), kind: *const [4]u8, data: []const u8) !void {
    const gpa = testing.allocator;
    var word: [4]u8 = undefined;
    std.mem.writeInt(u32, &word, @intCast(data.len), .big);
    try out.appendSlice(gpa, &word);
    const start = out.items.len;
    try out.appendSlice(gpa, kind);
    try out.appendSlice(gpa, data);
    std.mem.writeInt(u32, &word, std.hash.Crc32.hash(out.items[start..]), .big);
    try out.appendSlice(gpa, &word);
}

/// Encodes with row `y` using filter `y % 5` and one stored DEFLATE block.
fn encodePng(width: u32, height: u32, channels: usize, pixels: []const u8) ![]u8 {
    const gpa = testing.allocator;
    const stride = width * channels;
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(gpa);
    for (0..height) |y| {
        try raw.append(gpa, @intCast(y % 5));
        for (0..stride) |i| {
            const at = y * stride + i;
            const left: u8 = if (i >= channels) pixels[at - channels] else 0;
            const up: u8 = if (y > 0) pixels[at - stride] else 0;
            const corner: u8 = if (y > 0 and i >= channels) pixels[at - stride - channels] else 0;
            const predicted: u8 = switch (y % 5) {
                0 => 0,
                1 => left,
                2 => up,
                3 => @intCast((@as(u16, left) + up) / 2),
                else => paired.png.paeth(left, up, corner),
            };
            try raw.append(gpa, pixels[at] -% predicted);
        }
    }
    var zlib: std.ArrayList(u8) = .empty;
    defer zlib.deinit(gpa);
    const len: u16 = @intCast(raw.items.len);
    try zlib.appendSlice(gpa, &.{ 0x78, 0x01, 0x01, @truncate(len), @truncate(len >> 8), @truncate(~len), @truncate(~len >> 8) });
    try zlib.appendSlice(gpa, raw.items);
    var word: [4]u8 = undefined;
    std.mem.writeInt(u32, &word, std.hash.Adler32.hash(raw.items), .big);
    try zlib.appendSlice(gpa, &word);

    var header: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, if (channels == 4) 6 else 2, 0, 0, 0 };
    std.mem.writeInt(u32, header[0..4], width, .big);
    std.mem.writeInt(u32, header[4..8], height, .big);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, &paired.png.signature);
    try appendChunk(&out, "IHDR", &header);
    try appendChunk(&out, "IDAT", zlib.items[0..9]);
    try appendChunk(&out, "IDAT", zlib.items[9..]);
    try appendChunk(&out, "IEND", "");
    return out.toOwnedSlice(gpa);
}

test "PNG decoding covers every filter, both color types and damage" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var prng: std.Random.DefaultPrng = .init(37);
    var pixels: [6 * 10 * 4]u8 = undefined;
    prng.random().bytes(&pixels);
    for ([_]usize{ 3, 4 }) |channels| {
        const source = pixels[0 .. 6 * 10 * channels];
        const bytes = try encodePng(6, 10, channels, source);
        defer testing.allocator.free(bytes);
        const image = try paired.png.decode(arena.allocator(), bytes);
        try testing.expectEqual(6, image.width);
        try testing.expectEqual(10, image.height);
        for (0..60) |i| {
            try testing.expectEqualSlices(u8, source[i * channels ..][0..3], image.rgba[i * 4 ..][0..3]);
            try testing.expectEqual(if (channels == 4) source[i * 4 + 3] else 255, image.rgba[i * 4 + 3]);
        }
        try testing.expectError(error.CorruptPng, paired.png.decode(arena.allocator(), bytes[0 .. bytes.len - 5]));
        bytes[bytes.len / 2] ^= 1;
        try testing.expectError(error.CorruptPng, paired.png.decode(arena.allocator(), bytes));
    }
    try testing.expectError(error.NotPng, paired.png.decode(arena.allocator(), "GIF89a"));
}

test "authored pages are text-free and name real targets" {
    try testing.expect(paired.pages.all.len >= 12);
    for (paired.pages.all, 0..) |page, i| {
        errdefer std.debug.print("page {s}\n", .{page.id});
        for (paired.pages.all[0..i]) |other| try testing.expect(!std.mem.eql(u8, other.id, page.id));
        try testing.expect(std.mem.indexOfScalar(u8, page.html, '\r') == null);
        try testing.expect(page.targets.len > 0);

        const body = std.mem.indexOf(u8, page.html, "<body>").?;
        for (page.targets) |target| {
            try testing.expect(target.properties.len > 0);
            var buf: [64]u8 = undefined;
            const attribute = try std.fmt.bufPrint(&buf, " id=\"{s}\"", .{target.id});
            try testing.expectEqual(1, std.mem.count(u8, page.html[body..], attribute));
        }
        var in_tag = false;
        for (page.html[body..]) |byte| switch (byte) {
            '<' => in_tag = true,
            '>' => in_tag = false,
            else => try testing.expect(in_tag or std.ascii.isWhitespace(byte)),
        };
    }
}

test "altering a page adds one element" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const page = paired.pages.find("block-flow").?;
    const html = try paired.pages.alter(arena.allocator(), page.html);
    try testing.expectEqual(1, std.mem.count(u8, html, "id=\"altered\""));
    try testing.expectError(error.NoBody, paired.pages.alter(arena.allocator(), "<p>"));
    try testing.expectEqual(null, paired.pages.find("missing"));
}
