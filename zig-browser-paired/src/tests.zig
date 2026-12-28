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
    .{ .events = "click #go\n" },
    .{ .focus = "#go" },
    .{ .form = "#name value=\"a\" checked=false\n" },
    .{ .url = "https://paired.example/a" },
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
    // Each browser answered, but never about the same page.
    var silent_chrome = paired_record;
    silent_chrome.status = .@"error";
    silent_chrome.chrome_evidence = null;
    const apart = exampleReport(&.{ silent_zig, silent_chrome });
    try testing.expectEqual(null, apart.correctnessHash());
    try testing.expectEqualStrings("no page has evidence from both browsers", apart.failure() orelse return error.NotReported);
    try testing.expect(!apart.complete());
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

test "counts keep the statuses apart and pair only the first two" {
    var records: [6]report.SliceRecord = undefined;
    for (&records, [_]judge.Status{ .equal, .different, .unsupported, .@"error", .different, .input_independent }) |*r, status| {
        r.* = .{ .page = "p", .slice = .box, .status = status };
    }
    const counts: report.Counts = .of(&records, null);
    try testing.expectEqual(report.Counts{ .equal = 1, .different = 2, .input_independent = 1, .unsupported = 1, .@"error" = 1 }, counts);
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
    for ([_][]const u8{ "chrome_control", "zig_control" }) |side| {
        changed = base;
        if (side[0] == 'c') changed.chrome_control = @splat('b') else changed.zig_control = @splat('b');
        try testing.expect(!std.meta.eql(hash, exampleReport(&.{changed}).correctnessHash().?));
    }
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

test "authored pages name real targets and only text pages have text" {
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
        if (std.mem.startsWith(u8, page.id, "text-")) continue;
        // A `>` in a quoted value, as in `srcdoc`, does not end a tag.
        var in_tag = false;
        var quote: ?u8 = null;
        var at = body;
        while (at < page.html.len) : (at += 1) {
            const byte = page.html[at];
            if (quote) |q| {
                if (byte == q) quote = null;
            } else if (!in_tag and std.mem.startsWith(u8, page.html[at..], "<!--")) {
                at = std.mem.indexOfPos(u8, page.html, at, "-->").? + 2;
            } else switch (byte) {
                '<' => in_tag = true,
                '>' => in_tag = false,
                '"', '\'' => if (in_tag) {
                    quote = byte;
                } else return error.TextOnPage,
                else => try testing.expect(in_tag or std.ascii.isWhitespace(byte)),
            }
        }
        try testing.expect(!in_tag and quote == null);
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

test "event logs are compared as sequences and differences keep their position" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const chrome: judge.Evidence = .{ .events = "down #a\nfocus #a\nup #a\nclick #a\n" };
    for ([_]struct { []const u8, []const u8 }{
        .{ "down #a\nup #a\nclick #a\n", "only chrome: 2 [focus #a]" },
        .{ "down #a\nfocus #a\nup #a\nclick #a\nclick #a\n", "only zig: 5 [click #a]" },
        .{ "down #a\nup #a\nfocus #a\nclick #a prevented\n", "only chrome: 2 [focus #a], 4 [click #a]; only zig: 3 [focus #a], 4 [click #a prevented]" },
        .{ "", "only chrome: 1 [down #a], 2 [focus #a], 3 [up #a], 4 [click #a]" },
    }) |case| {
        const verdict = try judge.judge(a, chrome, .{ .events = case[0] });
        try testing.expectEqual(.different, verdict.status);
        try testing.expectEqualStrings(case[1], verdict.detail);
    }
}

test "focus, address and form differences are one line with both values" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const focus = try judge.judgeNamed(a, .{ "human", "agent" }, .{ .focus = "#a" }, .{ .focus = "none" });
    try testing.expectEqual(.different, focus.status);
    try testing.expectEqualStrings("human [#a] agent [none]", focus.detail);
    const url = try judge.judge(a, .{ .url = "u#x" }, .{ .url = "u" });
    try testing.expectEqualStrings("chrome [u#x] zig [u]", url.detail);
    const form = try judge.judge(a, .{ .form = "#a value=\"\"\n#b value=\"1\"\n" }, .{ .form = "#a value=\"\"\n#b value=\"\"\n" });
    try testing.expectEqual(.different, form.status);
    try testing.expectEqualStrings("control 2: chrome [#b value=\"1\"] zig [#b value=\"\"]", form.detail);
}

test "a row that input does not change is not an equal one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const names: judge.Names = .{ "chrome", "zig" };
    const after: judge.Evidence = .{ .focus = "#go" };
    const before: judge.Evidence = .{ .focus = "none" };
    const lost: judge.Evidence = .{ .failed = "Timeout" };
    const equal: judge.Verdict = .{ .status = .equal };
    for ([_]struct { [2]judge.Evidence, judge.Status, []const u8 }{
        .{ .{ before, before }, .equal, "" },
        .{ .{ after, after }, .input_independent, "both sides show the same without input" },
        .{ .{ after, before }, .input_independent, "chrome shows the same without input" },
        .{ .{ before, after }, .input_independent, "zig shows the same without input" },
        .{ .{ before, lost }, .@"error", "without input: zig failed: Timeout" },
        .{ .{ .{ .unsupported = "no" }, before }, .@"error", "without input: chrome unsupported: no" },
    }) |case| {
        const verdict = try judge.requireInput(a, names, equal, .{ after, after }, case[0]);
        try testing.expectEqual(case[1], verdict.status);
        try testing.expectEqualStrings(case[2], verdict.detail);
    }
    // Input or not, a difference is one.
    const different = try judge.requireInput(a, names, try judge.judge(a, after, before), .{ after, before }, .{ after, before });
    try testing.expectEqual(.different, different.status);
    try testing.expectEqualStrings("chrome [#go] zig [none]", different.detail);
}

test "a page visited without input is sent none" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // It leaves the page when used, so waiting for the landing would never end.
    const item = paired.interactions.find("input-link-click").?;
    var peer: Waiting = .{ .answers = &.{held} };
    defer peer.deinit();
    var s: Session = .init(arena.allocator(), .{ .ctx = &peer, .sendFn = Waiting.send, .recvFn = Waiting.recv });
    const outcome = try paired.interact.collectIdle(arena.allocator(), testing.io, &s, item, .{ .asynchronous = .fromSeconds(60) });
    try testing.expect(!outcome.lost);
    try testing.expectEqualStrings("wp", peer.log.items);
    try testing.expectEqual(item.slices().len, outcome.samples.count());
}

test "interactions are well formed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const documents = try paired.interactions.documents(a);
    var unpainted: usize = 0;
    for (&paired.interactions.all, 0..) |*item, i| {
        errdefer std.debug.print("page {s}\n", .{item.id});
        try testing.expect(std.mem.startsWith(u8, item.id, "input-"));
        for (paired.interactions.all[0..i]) |other| try testing.expect(!std.mem.eql(u8, other.id, item.id));
        try testing.expect(item.steps.len > 0);
        if (std.mem.startsWith(u8, item.id, "input-unpainted-")) {
            unpainted += 1;
            try testing.expect(std.mem.indexOf(u8, item.html, "background-color: transparent") != null);
        }
        var leaves: usize = 0;
        for (item.steps) |step| {
            if (!step.leaves) continue;
            leaves += 1;
            // Only a completed press leaves a page; the wait would otherwise come too early.
            const kind = switch (step.input) {
                .mouse => |m| m.type,
                .key => |k| k.type,
                .text => "insertText",
            };
            try testing.expect(std.mem.eql(u8, kind, "mouseReleased") or std.mem.eql(u8, kind, "keyDown"));
        }
        try testing.expectEqual(@as(usize, @intFromBool(item.lands != null)), leaves);
        try testing.expect((item.agent == null) == (item.no_agent.len > 0));
        if (item.agent) |acts| for (acts) |act| {
            const attribute = try std.fmt.allocPrint(a, " id=\"{s}\"", .{act.id});
            try testing.expectEqual(1, std.mem.count(u8, item.html, attribute));
        };
        if (item.lands) |path| if (std.mem.startsWith(u8, path, "/landed")) {
            const url = try std.mem.concat(a, u8, &.{ paired.interactions.origin, path });
            const known = for (documents) |d| {
                if (std.mem.eql(u8, d.url, url)) break true;
            } else false;
            try testing.expect(known);
        };
    }
    try testing.expectEqual(7, unpainted);
}

fn expectInput(expected: []const u8, step: paired.interactions.Step) !void {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    switch (step.input) {
        inline else => |params| try std.json.Stringify.value(params, .{ .emit_null_optional_fields = false }, &out.writer),
    }
    try testing.expectEqualStrings(expected, out.written());
}

test "the messages say what a mouse and a keyboard would" {
    const shift_tab = paired.interactions.find("input-shift-tab").?.steps;
    try expectInput("{\"type\":\"mouseMoved\",\"x\":60,\"y\":115,\"button\":\"none\",\"buttons\":0,\"clickCount\":0}", shift_tab[0]);
    try expectInput("{\"type\":\"mousePressed\",\"x\":60,\"y\":115,\"button\":\"left\",\"buttons\":1,\"clickCount\":1}", shift_tab[1]);
    try expectInput("{\"type\":\"mouseReleased\",\"x\":60,\"y\":115,\"button\":\"left\",\"buttons\":0,\"clickCount\":1}", shift_tab[2]);
    try expectInput("{\"type\":\"rawKeyDown\",\"key\":\"Tab\",\"code\":\"Tab\",\"windowsVirtualKeyCode\":9,\"modifiers\":8}", shift_tab[3]);
    try expectInput("{\"type\":\"keyUp\",\"key\":\"Tab\",\"code\":\"Tab\",\"windowsVirtualKeyCode\":9,\"modifiers\":8}", shift_tab[4]);
    const text = paired.interactions.find("input-type-textarea").?.steps;
    try expectInput("{\"type\":\"keyDown\",\"key\":\"a\",\"code\":\"KeyA\",\"text\":\"a\",\"windowsVirtualKeyCode\":65,\"modifiers\":0}", text[3]);
    try expectInput("{\"type\":\"keyDown\",\"key\":\"Enter\",\"code\":\"Enter\",\"text\":\"\\r\",\"windowsVirtualKeyCode\":13,\"modifiers\":0}", text[5]);
    const all = paired.interactions.find("input-select-all-delete").?.steps;
    try expectInput("{\"type\":\"rawKeyDown\",\"key\":\"a\",\"code\":\"KeyA\",\"windowsVirtualKeyCode\":65,\"modifiers\":2}", all[9]);
    try expectInput("{\"type\":\"rawKeyDown\",\"key\":\"Delete\",\"code\":\"Delete\",\"windowsVirtualKeyCode\":46,\"modifiers\":0}", all[11]);
    const twice = paired.interactions.find("input-char-after-keydown").?.steps;
    try expectInput("{\"type\":\"char\",\"key\":\"a\",\"code\":\"KeyA\",\"text\":\"a\",\"windowsVirtualKeyCode\":65,\"modifiers\":0}", twice[4]);
}

test "a page request is answered with its document and nothing else" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var script: Script = .{ .incoming = "{\"method\":\"Fetch.requestPaused\",\"params\":{\"requestId\":\"r1\",\"request\":{\"url\":\"https://paired.example/a\"}}}\x00" ++
        "{\"method\":\"Fetch.requestPaused\",\"params\":{\"requestId\":\"r2\",\"request\":{\"url\":\"https://paired.example/favicon.ico\"}}}\x00" ++
        "{\"method\":\"Other.event\",\"params\":{}}\x00{\"id\":2,\"result\":{}}\x00{\"id\":3,\"result\":{}}\x00{\"id\":1,\"result\":{}}\x00" };
    defer script.sent.deinit(testing.allocator);
    var site: paired.site.Site = .{ .arena = a, .documents = &.{.{ .url = "https://paired.example/a", .html = "<p>" }} };
    var s: Session = .init(a, script.link());
    s.listener = site.listener();
    _ = try s.call("Page.navigate", .{ .url = "https://paired.example/a" });

    var sent = std.mem.splitScalar(u8, script.sent.items, 0);
    _ = sent.next();
    for ([_][]const u8{ "r1", "r2" }, [_]i64{ 200, 404 }, [_][]const u8{ "PHA+", "" }) |id, code, body| {
        const message = try std.json.parseFromSliceLeaky(std.json.Value, a, sent.next().?, .{});
        try testing.expectEqualStrings("Fetch.fulfillRequest", paired.session.stringAt(message, &.{"method"}).?);
        try testing.expectEqualStrings(id, paired.session.stringAt(message, &.{ "params", "requestId" }).?);
        try testing.expectEqualStrings(body, paired.session.stringAt(message, &.{ "params", "body" }).?);
        try testing.expectEqual(code, message.object.get("params").?.object.get("responseCode").?.integer);
    }
    try testing.expectEqualStrings("", sent.rest());
}

/// A browser that acknowledges everything and answers waits from a list.
const Waiting = struct {
    /// Replies to `awaitPromise` requests; the last one repeats.
    answers: []const []const u8,
    waits: usize = 0,
    /// Pictures to answer with; the last one repeats.
    pictures: []const []const u8 = &.{""},
    taken_pictures: usize = 0,
    log: std.ArrayList(u8) = .empty,
    reply: std.Io.Writer.Allocating = .init(testing.allocator),
    taken: usize = 0,

    fn deinit(self: *Waiting) void {
        self.log.deinit(testing.allocator);
        self.reply.deinit();
    }

    fn send(ctx: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *Waiting = @ptrCast(@alignCast(ctx));
        const message = try std.json.parseFromSlice(std.json.Value, testing.allocator, bytes[0 .. bytes.len - 1], .{});
        defer message.deinit();
        const id = message.value.object.get("id").?.integer;
        if (std.mem.indexOf(u8, bytes, "awaitPromise") != null) {
            try self.log.append(testing.allocator, 'w');
            const answer = self.answers[@min(self.waits, self.answers.len - 1)];
            self.waits += 1;
            try self.reply.writer.print("{{\"id\":{d},{s}}}\x00", .{ id, answer });
            return;
        }
        if (std.mem.indexOf(u8, bytes, "\"Input.") != null) try self.log.append(testing.allocator, 'i');
        if (std.mem.indexOf(u8, bytes, "captureScreenshot") != null) {
            if (self.log.getLastOrNull() != 'p') try self.log.append(testing.allocator, 'p');
            const picture = self.pictures[@min(self.taken_pictures, self.pictures.len - 1)];
            self.taken_pictures += 1;
            try self.reply.writer.print("{{\"id\":{d},\"result\":{{\"data\":\"{s}\"}}}}\x00", .{ id, picture });
            return;
        }
        try self.reply.writer.print("{{\"id\":{d},\"result\":{{\"result\":{{\"value\":\"\"}}}}}}\x00", .{id});
    }

    fn recv(ctx: *anyopaque, buf: []u8) anyerror!usize {
        const self: *Waiting = @ptrCast(@alignCast(ctx));
        const rest = self.reply.written()[self.taken..];
        const n = @min(buf.len, rest.len);
        @memcpy(buf[0..n], rest[0..n]);
        self.taken += n;
        return n;
    }
};

const held = "\"result\":{\"result\":{\"value\":true}}";
const not_held = "\"result\":{\"result\":{\"value\":false}}";
const gone = "\"error\":{\"code\":-32000,\"message\":\"Inspected target navigated or closed\"}";

test "the next input and the pixels wait until the page has landed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const item = paired.interactions.find("input-link-enter").?;
    var peer: Waiting = .{ .answers = &.{ held, not_held, gone, not_held, held } };
    defer peer.deinit();
    var s: Session = .init(arena.allocator(), .{ .ctx = &peer, .sendFn = Waiting.send, .recvFn = Waiting.recv });
    const outcome = try paired.interact.collect(arena.allocator(), testing.io, &s, item, .{ .asynchronous = .fromSeconds(60) });
    try testing.expect(!outcome.lost);
    // Loading, three moves of the pointer, Tab, Enter down, landing, Enter up, painting.
    try testing.expectEqualStrings("w" ++ "iii" ++ "ii" ++ "i" ++ "wwww" ++ "i" ++ "w" ++ "p", peer.log.items);
}

/// The base64 of a picture of one pixel.
fn onePixel(arena: std.mem.Allocator, grey: u8) ![]const u8 {
    const file = try encodePng(1, 1, 4, &.{ grey, grey, grey, 255 });
    defer testing.allocator.free(file);
    const text = try arena.alloc(u8, std.base64.standard.Encoder.calcSize(file.len));
    return std.base64.standard.Encoder.encode(text, file);
}

fn pixelsOf(arena: std.mem.Allocator, peer: *Waiting, limit: std.Io.Duration) !paired.judge.Evidence {
    var s: Session = .init(arena, .{ .ctx = peer, .sendFn = Waiting.send, .recvFn = Waiting.recv });
    const item = paired.interactions.find("input-maxlength-shortened").?;
    const outcome = try paired.interact.collect(arena, testing.io, &s, item, .{ .asynchronous = limit });
    try testing.expect(!outcome.lost);
    return outcome.samples.get(.pixels).?.evidence;
}

test "the picture that counts is the one that stays" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fade: [6][]const u8 = undefined;
    for (&fade, 0..) |*picture, i| picture.* = try onePixel(arena, @intCast(i));
    // Two steps of the fade that look the same do not end it.
    fade[1] = fade[0];

    var fading: Waiting = .{ .answers = &.{held}, .pictures = &fade };
    defer fading.deinit();
    const seen = try pixelsOf(arena, &fading, .fromSeconds(60));
    try testing.expectEqualSlices(u8, &.{ 5, 5, 5, 255 }, seen.pixels.rgba);
    try testing.expect(fading.taken_pictures > fade.len);

    // More pictures than fit into the time, each unlike the one before.
    var blinking: [40][]const u8 = undefined;
    for (&blinking, 0..) |*picture, i| picture.* = fade[4 + i % 2];
    var restless: Waiting = .{ .answers = &.{held}, .pictures = &blinking };
    defer restless.deinit();
    const never = try pixelsOf(arena, &restless, .fromMilliseconds(400));
    try testing.expectEqualStrings("failed", @tagName(never));
    try testing.expectEqualStrings("the picture never stopped changing", never.failed);
}

test "a page that never gets there is an error and not evidence" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const item = paired.interactions.find("input-link-click").?;
    var peer: Waiting = .{ .answers = &.{ held, not_held } };
    defer peer.deinit();
    var s: Session = .init(arena.allocator(), .{ .ctx = &peer, .sendFn = Waiting.send, .recvFn = Waiting.recv });
    const outcome = try paired.interact.collect(arena.allocator(), testing.io, &s, item, .{ .asynchronous = .fromMilliseconds(20) });
    try testing.expect(!outcome.lost);
    for (item.slices()) |slice| {
        const why = outcome.samples.get(slice).?.evidence.failed;
        try testing.expect(std.mem.startsWith(u8, why, "the page never reached: location.pathname"));
    }
}

test "other comparisons stay out of the slices and out of the report's hash" {
    const row: report.Comparison.Row = .{ .page = "p", .slice = .events, .status = .different, .detail = "d", .evidence = .{ @splat('a'), @splat('b') } };
    var with = exampleReport(&.{paired_record});
    const without = with;
    with.comparisons = &.{.{ .member = "human_agent", .what = "w", .sides = .{ "human", "agent" }, .left_out = &.{.{ .page = "q", .reason = "r" }}, .rows = &.{row} }};
    try testing.expectEqual(without.correctnessHash().?, with.correctnessHash().?);
    try testing.expectEqual(null, with.failure());

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try with.write(&out.writer);
    const parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, out.written(), .{});
    defer parsed.deinit();
    const top = parsed.value.object;
    try testing.expectEqual(1, top.get("slices").?.array.items.len);
    try testing.expectEqual(0, top.get("summary").?.object.get("events").?.object.get("different").?.integer);
    const member = top.get("human_agent").?.object;
    try testing.expectEqual(1, member.get("summary").?.object.get("different").?.integer);
    const written = member.get("rows").?.array.items[0].object;
    try testing.expectEqualStrings(&@as([64]u8, @splat('a')), written.get("human_evidence_sha256").?.string);
    try testing.expectEqualStrings(&@as([64]u8, @splat('b')), written.get("agent_evidence_sha256").?.string);
    try testing.expect(written.get("human_control_sha256").? == .null);
    var controlled = with.comparisons[0];
    var controlled_row = row;
    controlled_row.control = .{ null, @splat('c') };
    controlled.rows = &.{controlled_row};
    try testing.expect(!std.meta.eql(controlled.hash().?, with.comparisons[0].hash().?));
    try testing.expectEqualStrings(&with.comparisons[0].hash().?, member.get("correctness_sha256").?.string);

    var one_sided = with.comparisons[0];
    one_sided.rows = &.{.{ .page = "p", .slice = .events, .status = .@"error", .evidence = .{ @splat('a'), null } }};
    try testing.expectEqual(null, one_sided.hash());
    // The other side's evidence in another row does not help.
    one_sided.rows = &.{ one_sided.rows[0], .{ .page = "q", .slice = .events, .status = .@"error", .evidence = .{ null, @splat('b') } } };
    try testing.expectEqual(null, one_sided.hash());
}

test "a comparison that could not be made fails the run but not the one with Chrome" {
    const row: report.Comparison.Row = .{ .page = "p", .slice = .dom, .status = .equal, .evidence = .{ @splat('a'), @splat('a') } };
    const good: report.Comparison = .{ .member = "human_agent", .what = "w", .sides = .{ "human", "agent" }, .rows = &.{row} };
    var lost = good;
    lost.problem = "did not start again";
    var empty = good;
    empty.rows = &.{};
    var run = exampleReport(&.{paired_record});
    run.comparisons = &.{good};
    try testing.expect(run.succeeded());
    for ([_]report.Comparison{ lost, empty }) |bad| {
        run.comparisons = &.{ good, bad };
        try testing.expectEqual(null, bad.hash());
        try testing.expect(!run.succeeded());
        try testing.expectEqual(null, run.failure());
        try testing.expect(run.correctnessHash() != null);
    }
}
