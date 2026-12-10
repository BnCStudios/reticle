//! Native, bounded CSSStyleDeclaration storage. The value grammar belongs to
//! the specified adapter; this layer handles state, priorities and shorthands.
const std = @import("std");
const css = @import("cascade.zig");
const V = @import("cssom_values.zig");

const max_entries = 96;
const max_name = 96;
const max_block = 8192;
const ws = " \n\r\t\x0c";
const wide = "initial inherit unset revert revert-layer";
pub const Fault = error{ Invalid, Unsupported, NoSpace };
const Source = enum { css_text, setter };

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, ws);
}
fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn equal(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn token(value: []const u8, terms: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, terms, ' ');
    while (it.next()) |t| if (same(t, value)) return t;
    return null;
}
fn custom(name: []const u8) bool {
    return name.len >= 3 and std.mem.startsWith(u8, name, "--");
}
fn excludedByAll(name: []const u8) bool {
    return custom(name) or token(name, "direction unicode-bidi") != null;
}
fn known(name: []const u8) bool {
    return same(name, "all") or css.specifiedValue(name, "initial") == .valid;
}
fn normalizedName(raw: []const u8, out: *[max_name]u8) Fault![]const u8 {
    if (raw.len > max_name or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
    if (raw.len == 0 or equal(raw, "-") or equal(raw, "--")) return error.Invalid;
    if (std.mem.indexOfScalar(u8, raw, '\\') != null) return error.Unsupported;
    for (raw, 0..) |byte, i| {
        if (std.ascii.isAlphabetic(byte) or byte == '-' or byte == '_' or byte >= 0x80) continue;
        if (i > 0 and !(i == 1 and raw[0] == '-') and std.ascii.isDigit(byte)) continue;
        return error.Invalid;
    }
    if (custom(raw)) {
        @memcpy(out[0..raw.len], raw);
    } else _ = std.ascii.lowerString(out[0..raw.len], raw);
    return out[0..raw.len];
}

const Entry = struct {
    name_bytes: [max_name]u8 = undefined,
    name_len: usize = 0,
    value: V.Serial,
    important: bool,

    fn init(property: []const u8, value: V.Serial, important: bool) Entry {
        var e: Entry = .{ .value = value, .important = important, .name_len = property.len };
        @memcpy(e.name_bytes[0..e.name_len], property);
        return e;
    }
    fn name(e: *const Entry) []const u8 {
        return e.name_bytes[0..e.name_len];
    }
};
const Family = struct { name: []const u8, members: []const []const u8, group: u8 };
const families = [_]Family{
    .{ .name = "margin", .members = &.{ "margin-top", "margin-right", "margin-bottom", "margin-left" }, .group = 1 },
    .{ .name = "margin-inline", .members = &.{ "margin-inline-start", "margin-inline-end" }, .group = 1 },
    .{ .name = "margin-block", .members = &.{ "margin-block-start", "margin-block-end" }, .group = 1 },
    .{ .name = "padding", .members = &.{ "padding-top", "padding-right", "padding-bottom", "padding-left" }, .group = 2 },
    .{ .name = "padding-inline", .members = &.{ "padding-inline-start", "padding-inline-end" }, .group = 2 },
    .{ .name = "padding-block", .members = &.{ "padding-block-start", "padding-block-end" }, .group = 2 },
    .{ .name = "inset", .members = &.{ "top", "right", "bottom", "left" }, .group = 3 },
    .{ .name = "inset-inline", .members = &.{ "inset-inline-start", "inset-inline-end" }, .group = 3 },
    .{ .name = "inset-block", .members = &.{ "inset-block-start", "inset-block-end" }, .group = 3 },
    .{ .name = "border-style", .members = &.{ "border-top-style", "border-right-style", "border-bottom-style", "border-left-style" }, .group = 4 },
    .{ .name = "border-width", .members = &.{ "border-top-width", "border-right-width", "border-bottom-width", "border-left-width" }, .group = 5 },
    .{ .name = "border-color", .members = &.{ "border-top-color", "border-right-color", "border-bottom-color", "border-left-color" }, .group = 6 },
    .{ .name = "overflow", .members = &.{ "overflow-x", "overflow-y" }, .group = 7 },
};
fn shorthand(name: []const u8) ?Family {
    for (families) |f| if (same(name, f.name)) return f;
    return null;
}
fn familyMember(f: Family, name: []const u8) bool {
    for (f.members) |n| if (same(n, name)) return true;
    return false;
}

/// Delimits CSS top-level tokens without treating a protected semicolon,
/// colon, or priority mark as outer syntax.
const Scan = struct {
    raw: []const u8,
    i: usize = 0,
    open: [20]u8 = undefined,
    depth: usize = 0,

    fn next(self: *Scan, delimiters: []const u8) Fault!?usize {
        while (self.i < self.raw.len) {
            const at = self.i;
            const b = self.raw[at];
            self.i += 1;
            if (b == '\\') {
                if (self.i == self.raw.len) return error.Invalid;
                self.i += 1;
                continue;
            }
            if (b == '\'' or b == '"') {
                while (self.i < self.raw.len and self.raw[self.i] != b) {
                    const inside = self.raw[self.i];
                    self.i += 1;
                    if (inside == '\\') {
                        if (self.i == self.raw.len) return error.Invalid;
                        if (self.raw[self.i] == '\r' and self.i + 1 < self.raw.len and self.raw[self.i + 1] == '\n') self.i += 1;
                        self.i += 1;
                    } else if (inside == '\r' or inside == '\n' or inside == '\x0c') return error.Invalid;
                }
                if (self.i == self.raw.len) return error.Invalid;
                self.i += 1;
                continue;
            }
            if (b == '/' and self.i < self.raw.len and self.raw[self.i] == '*') {
                const n = std.mem.indexOf(u8, self.raw[self.i + 1 ..], "*/") orelse return error.Invalid;
                self.i += n + 3;
                continue;
            }
            if (self.depth == 0 and std.mem.indexOfScalar(u8, delimiters, b) != null) return at;
            switch (b) {
                '(', '[', '{' => {
                    if (self.depth == self.open.len) return error.Unsupported;
                    self.open[self.depth] = switch (b) {
                        '(' => ')',
                        '[' => ']',
                        else => '}',
                    };
                    self.depth += 1;
                },
                ')', ']', '}' => {
                    if (self.depth == 0 or b != self.open[self.depth - 1]) return error.Invalid;
                    self.depth -= 1;
                },
                else => {},
            }
        }
        if (self.depth != 0) return error.Invalid;
        return null;
    }
};

fn sizeFamily(f: Family, value: []const u8) Fault![4]V.Serial {
    var t = @import("visual_values.zig").Tokens{ .raw = value };
    var slots: [4]V.Serial = undefined;
    var n: usize = 0;
    while (t.next() catch return error.Unsupported) |part| {
        if (n == f.members.len) return error.Invalid;
        slots[n] = V.one(part) catch return error.Unsupported;
        n += 1;
    }
    if (n == 0) return error.Invalid;
    if (n == 1) slots[1] = slots[0];
    if (n <= 2) slots[2] = slots[0];
    if (n <= 3) slots[3] = slots[1];
    return slots;
}

pub const Block = struct {
    entries: [max_entries]Entry = undefined,
    len: usize = 0,

    fn lookup(self: *const Block, name: []const u8) ?usize {
        for (self.entries[0..self.len], 0..) |*e, i| if (equal(e.name(), name)) return i;
        return null;
    }
    fn erase(self: *Block, slot: usize) void {
        std.mem.copyForwards(Entry, self.entries[slot .. self.len - 1], self.entries[slot + 1 .. self.len]);
        self.len -= 1;
    }
    fn put(self: *Block, name: []const u8, value: V.Serial, important: bool, source: Source) Fault!void {
        const found = self.lookup(name);
        if (found) |i| {
            if (source == .css_text) {
                if (self.entries[i].important and !important) return;
                self.erase(i);
            } else if (!same(name, "all")) {
                self.entries[i] = Entry.init(name, value, important);
                return;
            } else self.erase(i);
        }
        if (same(name, "all")) {
            var i: usize = 0;
            while (i < self.len) {
                const e = &self.entries[i];
                if (!excludedByAll(e.name()) and (source == .setter or important or !e.important))
                    self.erase(i)
                else
                    i += 1;
            }
        } else if (source == .css_text and !excludedByAll(name) and !important) {
            if (self.lookup("all")) |i| if (self.entries[i].important) return;
        }
        if (self.len == self.entries.len) return error.Unsupported;
        self.entries[self.len] = Entry.init(name, value, important);
        self.len += 1;
    }

    fn putOne(self: *Block, name: []const u8, raw: []const u8, important: bool, source: Source) Fault!void {
        var lexical: Scan = .{ .raw = raw };
        if (try lexical.next(";!") != null) return error.Invalid;
        const value = if (same(name, "all")) blk: {
            break :blk V.one(token(raw, wide) orelse return error.Invalid) catch return error.Unsupported;
        } else if (custom(name)) blk: {
            break :blk V.one(raw) catch return error.Unsupported;
        } else switch (css.specifiedValue(name, raw)) {
            .valid => |v| v,
            .invalid => return error.Invalid,
            .unsupported => return if (!known(name)) error.Invalid else error.Unsupported,
        };
        if (shorthand(name)) |f| {
            const parts = try sizeFamily(f, value.slice());
            for (f.members, parts[0..f.members.len]) |member, part| try self.put(member, part, important, source);
        } else try self.put(name, value, important, source);
    }

    pub fn set(self: *Block, name_raw: []const u8, raw: []const u8, priority: []const u8) Fault!void {
        var name_buf: [max_name]u8 = undefined;
        const name = normalizedName(name_raw, &name_buf) catch |failure| if (failure == error.Invalid) return else return failure;
        if (raw.len == 0) {
            _ = try self.remove(name);
            return;
        }
        const important = if (priority.len == 0) false else if (same(priority, "important")) true else return;
        var next = self.*;
        next.putOne(name, trim(raw), important, .setter) catch |failure| if (failure == error.Invalid) return else return failure;
        self.* = next;
    }

    /// Rebuild from the ordered declaration stream. An unsupported recognized
    /// value leaves the old block untouched; certified invalid declarations
    /// are dropped in the usual CSS recovery lane.
    pub fn setText(self: *Block, raw: []const u8) Fault!void {
        if (raw.len > max_block or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
        var next: Block = .{};
        var stream: Scan = .{ .raw = raw };
        var at: usize = 0;
        while (at < raw.len) {
            const delimiter = stream.next(";") catch |failure| switch (failure) {
                error.Invalid => break,
                else => return failure,
            };
            const end = delimiter orelse raw.len;
            const line = trim(raw[at..end]);
            at = if (delimiter == null) raw.len else end + 1;
            var header: Scan = .{ .raw = line };
            const marker = (try header.next(":")) orelse continue;
            var name_buf: [max_name]u8 = undefined;
            const name = normalizedName(trim(line[0..marker]), &name_buf) catch |failure| switch (failure) {
                error.Invalid => continue,
                else => return failure,
            };
            const value = trim(line[marker + 1 ..]);
            var tail: Scan = .{ .raw = value };
            const bang = try tail.next("!");
            const important = if (bang) |idx| same(trim(value[idx + 1 ..]), "important") else false;
            if (bang != null and !important) continue;
            next.putOne(name, trim(value[0 .. bang orelse value.len]), important, .css_text) catch |failure| switch (failure) {
                error.Invalid => continue,
                else => return failure,
            };
        }
        self.* = next;
    }

    fn selected(self: *const Block, name: []const u8, allow_all: bool) ?*const Entry {
        const own = self.lookup(name);
        const all = if (allow_all and !excludedByAll(name) and known(name)) self.lookup("all") else null;
        if (all) |i| {
            if (own) |j| {
                const a = self.entries[i].important;
                const b = self.entries[j].important;
                if (a == b and j > i or b and !a) return &self.entries[j];
            }
            return &self.entries[i];
        }
        return if (own) |i| &self.entries[i] else null;
    }

    const View = struct { value: V.Serial = .{}, important: bool = false };

    fn view(self: *const Block, name: []const u8, allow_all: bool) Fault!View {
        if (same(name, "all")) {
            const i = self.lookup("all") orelse return .{};
            const base = &self.entries[i];
            for (self.entries[0..self.len], 0..) |*e, j| {
                if (i == j or excludedByAll(e.name())) continue;
                if ((j > i and e.important == base.important or e.important and !base.important) and
                    (!equal(e.value.slice(), base.value.slice()) or e.important != base.important)) return .{};
            }
            return .{ .value = base.value, .important = base.important };
        }
        if (shorthand(name)) |f| {
            var vals: [4]*const Entry = undefined;
            for (f.members, 0..) |member, i| vals[i] = self.selected(member, allow_all) orelse return .{};
            const base = vals[0];
            var eq_all = true;
            var has_wide = false;
            for (vals[0..f.members.len]) |e| {
                if (e.important != base.important) return .{};
                if (!equal(e.value.slice(), base.value.slice())) eq_all = false;
                if (token(e.value.slice(), wide) != null) has_wide = true;
            }
            if (eq_all) return .{ .value = base.value, .important = base.important };
            if (has_wide) return .{};
            var n = f.members.len;
            if (n == 4 and equal(vals[1].value.slice(), vals[3].value.slice())) n = if (equal(vals[0].value.slice(), vals[2].value.slice())) 2 else 3;
            var text: V.Serial = .{};
            for (vals[0..n], 0..) |e, i| {
                if (i != 0) text.add(" ") catch return error.Unsupported;
                text.add(e.value.slice()) catch return error.Unsupported;
            }
            return .{ .value = text, .important = base.important };
        }
        const selected_entry = self.selected(name, allow_all) orelse return .{};
        return .{ .value = selected_entry.value, .important = selected_entry.important };
    }

    pub fn get(self: *const Block, raw: []const u8) Fault!View {
        var bytes: [max_name]u8 = undefined;
        const name = normalizedName(raw, &bytes) catch |failure| if (failure == error.Invalid) return .{} else return failure;
        return self.view(name, true);
    }

    pub fn item(self: *const Block, idx: usize) []const u8 {
        return if (idx < self.len) self.entries[idx].name() else "";
    }

    pub fn remove(self: *Block, raw: []const u8) Fault!V.Serial {
        var bytes: [max_name]u8 = undefined;
        const name = normalizedName(raw, &bytes) catch |failure| if (failure == error.Invalid) return .{} else return failure;
        const prior = try self.view(name, false);
        const group = shorthand(name);
        var i: usize = 0;
        while (i < self.len) {
            const e = &self.entries[i];
            const owns = equal(e.name(), name) or same(name, "all") and !excludedByAll(e.name()) or
                (if (group) |f| familyMember(f, e.name()) else false);
            if (owns) self.erase(i) else i += 1;
        }
        return prior.value;
    }

    pub fn serialize(self: *const Block, out: []u8) Fault![]const u8 {
        // Serializing an overriding declaration after 'all' requires the
        // full exposed property registry, not the subset this adapter owns.
        if (self.lookup("all") != null and (try self.view("all", true)).value.len == 0) return error.Unsupported;
        var at: usize = 0;
        var seen: [max_entries]bool = @splat(false);
        outer: for (self.entries[0..self.len], 0..) |*e, i| {
            if (seen[i] or !e.important and self.lookup("all") != null and !same(e.name(), "all") and !excludedByAll(e.name())) continue;
            for (families) |f| {
                if (!familyMember(f, e.name())) continue;
                const serialized = try self.view(f.name, false);
                if (serialized.value.len == 0) continue;
                var min: usize = i;
                var max: usize = i;
                for (f.members) |member| {
                    const slot = self.lookup(member) orelse continue :outer;
                    min = @min(min, slot);
                    max = @max(max, slot);
                }
                if (min != i) continue;
                var blocked = false;
                for (self.entries[min .. max + 1]) |*between| {
                    for (families) |other| {
                        if (other.group == f.group and !equal(other.name, f.name) and familyMember(other, between.name())) blocked = true;
                    }
                }
                if (blocked) continue;
                for (f.members) |member| seen[self.lookup(member).?] = true;
                try declaration(out, &at, f.name, serialized.value.slice(), serialized.important);
                continue :outer;
            }
            try declaration(out, &at, e.name(), e.value.slice(), e.important);
        }
        return out[0..at];
    }
};

fn append(out: []u8, at: *usize, data: []const u8) Fault!void {
    if (data.len > out.len - at.*) return error.NoSpace;
    @memcpy(out[at.*..][0..data.len], data);
    at.* += data.len;
}
fn declaration(out: []u8, at: *usize, name: []const u8, text: []const u8, important: bool) Fault!void {
    if (at.* != 0) try append(out, at, " ");
    try append(out, at, name);
    try append(out, at, ": ");
    try append(out, at, text);
    if (important) try append(out, at, " !important");
    try append(out, at, ";");
}

test "declaration setter differs from duplicate declaration importance and preserves custom case" {
    var s: Block = .{};
    try s.setText("width: 20px!important; width: 1px; --Face: 'a;b'; --face: sky;");
    try std.testing.expectEqualStrings("20px", (try s.get("width")).value.slice());
    try std.testing.expectEqualStrings("'a;b'", (try s.get("--Face")).value.slice());
    try s.set("WIDTH", "4px", "");
    try std.testing.expectEqualStrings("4px", (try s.get("width")).value.slice());
    try std.testing.expect(!(try s.get("width")).important);
    try s.set("width", "pink", "");
    try std.testing.expectEqualStrings("4px", (try s.get("width")).value.slice());
    try std.testing.expectEqualStrings("sky", (try s.remove("--face")).slice());
    try std.testing.expectEqualStrings("'a;b'", (try s.get("--Face")).value.slice());
}

test "all masks only covered properties and preserves the mixed shorthand guard" {
    var s: Block = .{};
    try s.setText("margin:10px; all:revert; margin-bottom:17px; direction:rtl; --user:keep");
    try std.testing.expectEqualStrings("", (try s.get("margin")).value.slice());
    try std.testing.expectEqualStrings("", (try s.get("all")).value.slice());
    try std.testing.expectEqualStrings("revert", (try s.get("font")).value.slice());
    try std.testing.expectEqualStrings("17px", (try s.get("margin-bottom")).value.slice());
    _ = try s.remove("all");
    try std.testing.expectEqualStrings("rtl", (try s.get("direction")).value.slice());
    try std.testing.expectEqualStrings("keep", (try s.get("--user")).value.slice());
    try std.testing.expectEqualStrings("", (try s.get("margin-bottom")).value.slice());
}

test "shorthand cssText cannot move across a different logical group" {
    var s: Block = .{};
    var out: [512]u8 = undefined;
    try s.setText("margin:10px; margin-inline:10px; margin-block:10px; margin-inline-end:10px; margin-bottom:10px");
    const want = "margin-top: 10px; margin-right: 10px; margin-left: 10px; margin-inline-start: 10px; margin-block: 10px; margin-inline-end: 10px; margin-bottom: 10px;";
    try std.testing.expectEqualStrings(want, try s.serialize(&out));
}
