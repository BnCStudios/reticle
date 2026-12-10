//! Mutable CSSOM @keyframes roster, with detached object handles kept live.
const std = @import("std");
const T = @import("cssom_tokens.zig");
const D = @import("cssom_declarations.zig");

const Fault = T.Fault;
const max_frames = 48;
const max_input = 8192;
const ws = " \t\n\x0c\r";
fn trim(input: []const u8) []const u8 {
    return std.mem.trim(u8, input, ws);
}
fn write(out: []u8, pos: *usize, bytes: []const u8) Fault!void {
    if (bytes.len > out.len - pos.*) return error.NoSpace;
    @memcpy(out[pos.*..][0..bytes.len], bytes);
    pos.* += bytes.len;
}
fn findBlockEnd(src: []const u8, start: usize) Fault!usize {
    var depth: usize = 1;
    var i = start + 1;
    var quote: u8 = 0;
    while (i < src.len) : (i += 1) {
        if (src[i] == '\\') {
            i += 1;
            if (i == src.len) return error.Invalid;
        } else if (quote != 0) {
            if (src[i] == quote) quote = 0;
        } else if (src[i] == '"' or src[i] == '\'') {
            quote = src[i];
        } else if (std.mem.startsWith(u8, src[i..], "/*")) {
            const len = std.mem.indexOf(u8, src[i + 2 ..], "*/") orelse return error.Invalid;
            i += len + 3;
        } else if (src[i] == '{') {
            depth += 1;
            if (depth > 12) return error.Unsupported;
        } else if (src[i] == '}') {
            depth -= 1;
            if (depth == 0) return i;
        }
    }
    return error.Invalid;
}

pub const Frame = struct {
    keys: T.Keyframes,
    style_bytes: [768]u8 = undefined,
    style_len: usize = 0,
    parent_rule: ?u32 = null,
    parent_sheet: ?u32 = null,

    pub fn attached(self: *const Frame) bool {
        return self.parent_rule != null and self.parent_sheet != null;
    }

    fn parse(src: []const u8, consumed: *usize) Fault!Frame {
        if (src.len > max_input) return error.Unsupported;
        const start = std.mem.indexOfScalar(u8, src, '{') orelse return error.Invalid;
        const end = try findBlockEnd(src, start);
        var out: Frame = .{ .keys = try T.Keyframes.parse(src[0..start]) };
        var style: D.Block = .{};
        try style.setText(src[start + 1 .. end]);
        var i: usize = 0;
        while (i < style.len) {
            const name = style.item(i);
            // Animation declarations marked !important do not participate.
            if ((try style.get(name)).important) {
                var buffer: [96]u8 = undefined;
                @memcpy(buffer[0..name.len], name);
                _ = try style.remove(buffer[0..name.len]);
            } else i += 1;
        }
        out.style_len = (try style.serialize(&out.style_bytes)).len;
        consumed.* = end + 1;
        return out;
    }

    pub fn cssText(self: *const Frame, out: []u8) Fault![]const u8 {
        var pos = (try self.keys.serialize(out)).len;
        try write(out, &pos, " { ");
        try write(out, &pos, self.style_bytes[0..self.style_len]);
        if (self.style_len != 0) try write(out, &pos, " ");
        try write(out, &pos, "}");
        return out[0..pos];
    }
};

/// IDs are monotonically allocated handles, never reused within this bounded
/// sheet. Detaching removes a live index but retains the old object itself.
pub const Frames = struct {
    pub const Handle = u8;
    body: [max_frames]Frame = undefined,
    used: usize = 0,
    ordered: [max_frames]Handle = undefined,
    len: usize = 0,
    name: [256]u8 = undefined,
    name_len: usize = 0,
    id: u32,
    sheet: u32,

    pub fn parse(text: []const u8, id: u32, sheet: u32) Fault!Frames {
        const src = trim(text);
        if (src.len > max_input) return error.Unsupported;
        if (src.len < 12 or !std.ascii.startsWithIgnoreCase(src, "@keyframes")) return error.Invalid;
        if (std.mem.indexOfScalar(u8, ws, src[10]) == null) return error.Invalid;
        const start = std.mem.indexOfScalar(u8, src, '{') orelse return error.Invalid;
        const end = try findBlockEnd(src, start);
        if (trim(src[end + 1 ..]).len != 0) return error.Invalid;
        var out: Frames = .{ .id = id, .sheet = sheet };
        out.name_len = (try T.parseKeyframesName(src[10..start], &out.name)).len;
        var rest = trim(src[start + 1 .. end]);
        while (rest.len != 0) {
            var consumed: usize = 0;
            const frame = try Frame.parse(rest, &consumed);
            _ = try out.add(frame);
            rest = trim(rest[consumed..]);
        }
        return out;
    }

    pub fn getName(self: *const Frames) []const u8 {
        return self.name[0..self.name_len];
    }

    pub fn rename(self: *Frames, name: []const u8) Fault!void {
        if (name.len > self.name.len or !std.unicode.utf8ValidateSlice(name)) return error.Unsupported;
        @memcpy(self.name[0..name.len], name);
        self.name_len = name.len;
    }

    fn add(self: *Frames, frame: Frame) Fault!Handle {
        if (self.used == max_frames) return error.Unsupported;
        const id: Handle = @intCast(self.used);
        self.body[id] = frame;
        self.body[id].parent_rule = self.id;
        self.body[id].parent_sheet = self.sheet;
        self.ordered[self.len] = id;
        self.len += 1;
        self.used += 1;
        return id;
    }

    pub fn append(self: *Frames, raw: []const u8) Fault!void {
        var consumed: usize = 0;
        const frame = Frame.parse(trim(raw), &consumed) catch |e| if (e == error.Invalid) return else return e;
        if (trim(trim(raw)[consumed..]).len != 0) return;
        _ = try self.add(frame);
    }

    pub fn get(self: *const Frames, id: Handle) ?*const Frame {
        return if (id < self.used) &self.body[id] else null;
    }

    pub fn at(self: *const Frames, ordinal: usize) ?Handle {
        return if (ordinal < self.len) self.ordered[ordinal] else null;
    }

    fn matchingOrdinal(self: *const Frames, raw: []const u8) Fault!?usize {
        const keys = T.Keyframes.parse(raw) catch |e| if (e == error.Invalid) return null else return e;
        var i = self.len;
        while (i > 0) {
            i -= 1;
            const candidate = self.body[self.ordered[i]].keys;
            if (keys.len != candidate.len) continue;
            for (keys.offsets[0..keys.len], candidate.offsets[0..candidate.len]) |a, b| {
                if (a.pct != b.pct) break;
                if (a.phase) |phase| {
                    if (b.phase == null or !std.mem.eql(u8, phase, b.phase.?)) break;
                } else if (b.phase != null) break;
            } else return i;
        }
        return null;
    }

    pub fn find(self: *const Frames, raw: []const u8) Fault!?Handle {
        return if (try self.matchingOrdinal(raw)) |i| self.ordered[i] else null;
    }

    pub fn remove(self: *Frames, raw: []const u8) Fault!void {
        const i = (try self.matchingOrdinal(raw)) orelse return;
        self.body[self.ordered[i]].parent_rule = null;
        self.body[self.ordered[i]].parent_sheet = null;
        std.mem.copyForwards(Handle, self.ordered[i .. self.len - 1], self.ordered[i + 1 .. self.len]);
        self.len -= 1;
    }

    pub fn cssText(self: *const Frames, out: []u8) Fault![]const u8 {
        var pos: usize = 0;
        var stable_name: [1024]u8 = undefined;
        try write(out, &pos, "@keyframes ");
        try write(out, &pos, try T.serializeKeyframesName(self.getName(), &stable_name));
        try write(out, &pos, " {");
        for (self.ordered[0..self.len]) |id| {
            try write(out, &pos, "\n  ");
            pos += (try self.body[id].cssText(out[pos..])).len;
        }
        try write(out, &pos, "\n}");
        return out[0..pos];
    }
};

test "append consumes exactly one frame and a removed handle stays detached" {
    var f = try Frames.parse("@keyframes Demo { from {top:0;} to {top:20px;} }", 17, 23);
    const start = f.at(0).?;
    try f.append("25% {top:5px;} 40% {top:6px;}");
    try std.testing.expectEqual(@as(usize, 2), f.len);
    try f.append("from {top:1px!important; opacity:0.25;}");
    const later = (try f.find("0%")).?;
    try std.testing.expect(later != start);
    try f.remove("from");
    try std.testing.expect(!f.get(later).?.attached() and f.get(start).?.attached());
    var out: [256]u8 = undefined;
    try std.testing.expectEqualStrings("0% { opacity: 0.25; }", try f.get(later).?.cssText(&out));
}
