//! The addresses in a style sheet, which are relative to the file that they are in (CSS Values 4, 4.5.1).

const std = @import("std");
const css_mod = @import("css");
const render_mod = @import("render");
const data_url = @import("data_url.zig");
const loads_mod = @import("loads.zig");

const Allocator = std.mem.Allocator;

/// Whether a `url()` can be in the text.
pub fn mayBeIn(text: []const u8) bool {
    var from: usize = 0;
    while (std.mem.findScalarPos(u8, text, from, '(')) |at| : (from = at + 1) {
        if (at >= 3 and std.ascii.eqlIgnoreCase(text[at - 3 .. at], "url")) return true;
    }
    return false;
}

/// Where the addresses are relative to that only have a note of it: `mark`, a number and a colon before what
/// the sheet has. Whole addresses could make a sheet longer than any may be.
pub const Bases = struct {
    allocator: Allocator,
    known: std.StringArrayHashMapUnmanaged(void) = .empty,
    /// The number of the first one. None is given twice, as a sheet can stay for longer than its document.
    first: usize = 0,

    /// No text has this character, and it needs no quotes.
    const mark = "\u{fdd0}";

    pub fn init(allocator: Allocator) Bases {
        return .{ .allocator = allocator };
    }

    pub fn clear(self: *Bases) void {
        for (self.known.keys()) |base| self.allocator.free(base);
        self.first += self.known.count();
        self.known.clearRetainingCapacity();
    }

    pub fn deinit(self: *Bases) void {
        self.clear();
        self.known.deinit(self.allocator);
        self.* = undefined;
    }

    fn numberOf(self: *Bases, base: []const u8) Allocator.Error!usize {
        const found = try self.known.getOrPut(self.allocator, base);
        if (!found.found_existing) {
            errdefer self.known.swapRemoveAt(found.index);
            found.key_ptr.* = try self.allocator.dupe(u8, base);
        }
        return self.first + found.index;
    }

    /// The whole address for one with a note, and `address` itself for any other. Null when there is none.
    pub fn resolve(self: *const Bases, a: Allocator, address: []const u8) Allocator.Error!?[]const u8 {
        if (!std.mem.startsWith(u8, address, mark)) return address;
        const colon = std.mem.findScalar(u8, address, ':') orelse return address;
        const number = std.fmt.parseInt(usize, address[mark.len..colon], 10) catch return address;
        if (number < self.first or number - self.first >= self.known.count()) return address;
        return loads_mod.resolveAgainst(a, self.known.keys()[number - self.first], address[colon + 1 ..]) catch |err|
            return if (err == error.OutOfMemory) error.OutOfMemory else null;
    }

    /// A value of a property with whole addresses, for script.
    pub fn resolveAll(self: *const Bases, a: Allocator, value: []const u8) Allocator.Error![]const u8 {
        if (std.mem.find(u8, value, mark) == null) return value;
        var tokens = css_mod.Tokenizer.init(value, .{}) catch return value;
        var out: std.ArrayList(u8) = .empty;
        var copied: usize = 0;
        while (true) {
            const token = tokens.next() catch return value;
            if (token.kind == .eof) break;
            if (token.kind != .url) continue;
            const address = try render_mod.styleUrlText(a, token.text);
            if (!std.mem.startsWith(u8, address, mark)) continue;
            const full = try self.resolve(a, address) orelse continue;
            try out.appendSlice(a, value[copied..token.start]);
            try appendUrl(a, &out, full);
            copied = token.end;
        }
        try out.appendSlice(a, value[copied..]);
        return out.items;
    }
};

fn appendUrl(a: Allocator, out: *std.ArrayList(u8), address: []const u8) Allocator.Error!void {
    try out.appendSlice(a, "url(\"");
    for (address) |c| switch (c) {
        '"', '\\' => try out.appendSlice(a, &.{ '\\', c }),
        '\n', '\r', '\x0c' => {},
        else => try out.append(a, c),
    };
    try out.appendSlice(a, "\")");
}

/// At most what `appendUrl` adds.
fn urlSize(address: []const u8) usize {
    var size = "url(\"\")".len + address.len;
    for (address) |c| size += @intFromBool(c == '"' or c == '\\');
    return size;
}

pub const Made = struct {
    text: []const u8,
    /// Notes can take a sheet over what is given, which its own text was not.
    limits: css_mod.Limits,
};

/// The text of a sheet from `base` with whole addresses in its rules, so that they stay the same wherever a
/// style goes. Those of `@import` and `@namespace` are outside of the blocks and stay as they are. From where
/// `limits` has no more room for them, they get a note of their base, which is then in `bases`. Returns
/// `text` itself if there is nothing to change; all else is in the memory of `arena`.
pub fn absolute(arena: Allocator, text: []const u8, base: []const u8, bases: *Bases, limits: css_mod.Limits) Allocator.Error!Made {
    const same: Made = .{ .text = text, .limits = limits };
    if (base.len == 0 or !mayBeIn(text)) return same;
    var tokens = css_mod.Tokenizer.init(text, limits) catch return same;
    // What is only for one address must not add up.
    var scratch: std.heap.ArenaAllocator = .init(bases.allocator);
    defer scratch.deinit();
    var note_buf: [32]u8 = undefined;
    var note: ?[]const u8 = null;
    var out: std.ArrayList(u8) = .empty;
    var depth: usize = 0;
    var copied: usize = 0;
    while (true) {
        const token = tokens.next() catch return same;
        switch (token.kind) {
            .eof => break,
            .lbrace => depth += 1,
            .rbrace => depth -|= 1,
            .url => if (depth > 0) {
                _ = scratch.reset(.retain_capacity);
                const address = try render_mod.styleUrlText(scratch.allocator(), token.text);
                if (address.len == 0 or address[0] == '#' or data_url.isDataUrl(address)) continue;
                if (note == null) {
                    const full = loads_mod.resolveAgainst(scratch.allocator(), base, address) catch |err| {
                        if (err == error.OutOfMemory) return error.OutOfMemory;
                        continue;
                    } orelse continue;
                    if (out.items.len + (token.start - copied) + urlSize(full) + (text.len - token.end) <= limits.max_input_bytes) {
                        try out.appendSlice(arena, text[copied..token.start]);
                        try appendUrl(arena, &out, full);
                        copied = token.end;
                        continue;
                    }
                    note = std.fmt.bufPrint(&note_buf, "{s}{d}:", .{ Bases.mark, try bases.numberOf(base) }) catch unreachable;
                }
                // It goes before the first character of the address, which stays as it is written.
                var at = token.start + "url(".len;
                while (css_mod.parser.trimCss(text[at..][0..1]).len == 0) at += 1;
                if (text[at] == '"' or text[at] == '\'') at += 1;
                try out.appendSlice(arena, text[copied..at]);
                try out.appendSlice(arena, note.?);
                copied = at;
            },
            else => {},
        }
    }
    if (copied == 0) return same;
    try out.appendSlice(arena, text[copied..]);
    var made: Made = .{ .text = out.items, .limits = limits };
    made.limits.max_input_bytes = @max(limits.max_input_bytes, out.items.len);
    return made;
}

const testing = std.testing;

fn expectAbsolute(expected: []const u8, text: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var bases: Bases = .init(testing.allocator);
    defer bases.deinit();
    try testing.expectEqualStrings(expected, (try absolute(arena.allocator(), text, "https://cdn.example/css/a.css?v=1", &bases, .{})).text);
    try testing.expectEqual(0, bases.known.count());
}

test "addresses in rules become whole, and nothing else changes" {
    try expectAbsolute(
        "@import url(b.css); a { background: RED url(\"https://cdn.example/img/x.png\") 0 0, url(\"https://cdn.example/css/y.png?q#f\") }",
        "@import url(b.css); a { background: RED url(../img/x.png) 0 0, url( 'y.png?q#f' ) }",
    );
    try expectAbsolute(
        "@media print { a { content: URL(#x) url() \"url(s)\" /* url(c) */ url(\"https://cdn.example/r.png\") } } b { c: url(data:,x) }",
        "@media print { a { content: URL(#x) url() \"url(s)\" /* url(c) */ uRl(\"/r\\2e png\") } } b { c: url(data:,x) }",
    );
    try expectAbsolute("a { b: url(\"https://other.example/x\") }", "a { b: url(//other.example/x) }");
    try expectAbsolute("a { b: curl(x) ", "a { b: curl(x) ");
}

test "addresses that there is no room for are still relative to their sheet" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var bases: Bases = .init(testing.allocator);
    defer bases.deinit();
    const text = "a { b: url(x.png), url(#f) } c { d: url( '../y\\2e png' ) url(data:,x) url(/z) }";
    const limits: css_mod.Limits = .{ .max_input_bytes = text.len + 30 };
    for ([_]usize{ 0, 1 }) |number| {
        const made = try absolute(a, text, "https://cdn.example/css/a.css", &bases, limits);
        try testing.expectEqualStrings(
            try std.fmt.allocPrint(a, "a {{ b: url(\"https://cdn.example/css/x.png\"), url(#f) }} c {{ d: url( '{1s}{0d}:../y\\2e png' ) url(data:,x) url({1s}{0d}:/z) }}", .{ number, Bases.mark }),
            made.text,
        );
        try testing.expect(made.limits.max_input_bytes >= made.text.len);
        const note = try std.fmt.allocPrint(a, Bases.mark ++ "{d}:../y.png", .{number});
        try testing.expectEqualStrings("https://cdn.example/y.png", (try bases.resolve(a, note)).?);
        try testing.expectEqualStrings(
            "url(\"https://cdn.example/y.png\") 1px, url(k)",
            try bases.resolveAll(a, try std.fmt.allocPrint(a, "url('{s}') 1px, url(k)", .{note})),
        );
        // Another document gives other numbers, and does not know this one.
        bases.clear();
        try testing.expectEqualStrings(note, (try bases.resolve(a, note)).?);
    }
    for ([_][]const u8{ "", "x", "\u{fdd0}", "\u{fdd0}:x", "\u{fdd0}x:y", "\u{fdd0}99999999999999999999999:x" }) |other| try testing.expectEqualStrings(other, (try bases.resolve(a, other)).?);
}

test "many short addresses in a long directory take no more memory than the limits give" {
    const count = 2000;
    const base = "https://cdn.example/" ++ @as([4000]u8, @splat('d')) ++ "/a.css";
    const text = "a { b: " ++ @as([count * "url(x) ".len]u8, @bitCast(@as([count]["url(x) ".len]u8, @splat("url(x) ".*)))) ++ "}";
    const limits: css_mod.Limits = .{ .max_input_bytes = 64 << 10 };
    var bases: Bases = .init(testing.allocator);
    defer bases.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const made = try absolute(arena.allocator(), text, base, &bases, limits);
    try testing.expect(made.text.len <= limits.max_input_bytes + "\u{fdd0}0:".len * count);
    try testing.expect(arena.queryCapacity() < 8 * limits.max_input_bytes);
    try testing.expectEqual(count, std.mem.count(u8, made.text, "url("));
    try testing.expectEqualStrings(base[0 .. base.len - "a.css".len] ++ "x", (try bases.resolve(arena.allocator(), "\u{fdd0}0:x")).?);
}
