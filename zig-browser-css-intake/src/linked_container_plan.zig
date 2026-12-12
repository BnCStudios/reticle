//! Optionally retain live linked width guards during the ordinary CSS
//! normalization pass. This does not authorize fetch or prove container size.
const std = @import("std");
const media = @import("media.zig");
const values = @import("container_values.zig");
const certified = @import("certified.zig");
const cascade = @import("cascade");

const Digest = [32]u8;
fn sha(s: []const u8) Digest {
    var hash: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(s, &hash, .{});
    return hash;
}
const Span = struct { start: usize, end: usize };
pub const Identity = struct { ordinal: usize, path_sha: Digest, body_sha: Digest, total_len: usize, preamble: usize };
pub const Scope = struct { span: Span, query: values.Query };
pub const Guard = struct {
    source: Identity,
    leaf: Span,
    flat: usize,
    scopes: [media.max_linked_guard_depth]Scope = undefined,
    count: usize = 0,
    pub fn entries(self: *const Guard) []const Scope {
        return self.scopes[0..self.count];
    }
};
const CounterDefinition = struct {
    source: Identity,
    original: Span,
    name: []const u8,
};
const blank = " \t\n\r\x0c";
fn unpad(bytes: []const u8) []const u8 {
    return std.mem.trim(u8, bytes, blank);
}
fn identTail(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_';
}
fn unusedSimpleName(name: []const u8) bool {
    if (name.len == 0 or name.len > 48 or !std.ascii.isAlphabetic(name[0])) return false;
    for (name) |c| if (!identTail(c)) return false;
    // Do not defer definitions with any implicit UA/default marker role.
    inline for (std.enums.values(cascade.ListStyle)) |style| {
        if (std.ascii.eqlIgnoreCase(name, @tagName(style))) return false;
    }
    for ([_][]const u8{ "disclosure-open", "disclosure-closed", "lower-alpha", "upper-alpha", "lower-latin", "upper-latin", "lower-roman", "upper-roman", "inherit", "initial", "unset", "revert", "revert-layer", "default" }) |reserved|
        if (std.ascii.eqlIgnoreCase(name, reserved)) return false;
    return true;
}
fn isSimplePaddedDecimal(body: []const u8) bool {
    var descriptors = std.mem.splitScalar(u8, body, ';');
    var decimal = false;
    var pad = false;
    while (descriptors.next()) |entry| {
        const descriptor = unpad(entry);
        if (descriptor.len == 0) continue;
        const split = std.mem.indexOfScalar(u8, descriptor, ':') orelse return false;
        const value = unpad(descriptor[split + 1 ..]);
        var parts = std.mem.tokenizeAny(u8, value, blank);
        const first = parts.next() orelse return false;
        const second = parts.next() orelse return false;
        if (parts.next() != null) return false;
        const key = unpad(descriptor[0..split]);
        if (std.ascii.eqlIgnoreCase(key, "system") and !decimal) {
            if (!std.ascii.eqlIgnoreCase(first, "extends") or !std.ascii.eqlIgnoreCase(second, "decimal")) return false;
            decimal = true;
        } else if (std.ascii.eqlIgnoreCase(key, "pad") and !pad) {
            if (first.len > 2 or first.len == 0) return false;
            for (first) |c| if (!std.ascii.isDigit(c)) return false;
            const length = std.fmt.parseInt(u8, first, 10) catch return false;
            if (length > 16 or second.len != 3 or second[0] != second[2] or (second[0] != '\'' and second[0] != '"') or !std.ascii.isDigit(second[1])) return false;
            pad = true;
        } else return false;
    }
    return decimal and pad;
}
fn canName(raw: []const u8, name: []const u8) bool {
    // Escapes, comment token boundaries and unmodeled runtime token input
    // cannot supply absence. CSS variables may forward existing tokens;
    // every retained declaration, authored inline value and registered
    // initial value is checked below.
    if (std.mem.indexOfScalar(u8, raw, '\\') != null or std.mem.indexOf(u8, raw, "/*") != null or
        std.ascii.findIgnoreCase(raw, "attr(") != null or std.ascii.findIgnoreCase(raw, "env(") != null) return true;
    var at: usize = 0;
    while (at < raw.len) {
        if (!identTail(raw[at])) {
            at += 1;
            continue;
        }
        const start = at;
        while (at < raw.len and identTail(raw[at])) : (at += 1) {}
        if (std.ascii.eqlIgnoreCase(raw[start..at], name)) return true;
    }
    return false;
}

pub const Plan = struct {
    a: std.mem.Allocator,
    marks: std.ArrayList(Guard) = .empty,
    counters: std.ArrayList(CounterDefinition) = .empty,
    curr: ?Identity = null,
    current_body: []const u8 = "",
    joint_source: ?@import("joint_linked_images.zig").Stamp = null,
    independent_mask_sources: ?@import("linked_mask_definition.zig").Coverage = null,
    pub fn begin(self: *Plan, id: usize, path: []const u8, preamble: usize, body: []const u8) !void {
        if (self.curr != null or preamble > body.len or path.len == 0) return error.UnprovedLinkedContainer;
        self.curr = .{ .ordinal = id, .path_sha = sha(path), .body_sha = sha(body), .total_len = body.len, .preamble = preamble };
        self.current_body = body;
    }
    pub fn end(self: *Plan) !void {
        const id = self.curr orelse return error.UnprovedLinkedContainer;
        if (id.total_len != self.current_body.len or !std.mem.eql(u8, &id.body_sha, &sha(self.current_body))) return error.UnprovedLinkedContainer;
        self.curr = null;
        self.current_body = "";
    }
    pub fn sink(self: *Plan) media.LinkedGuardSink {
        return .{ .ctx = self, .enroll = enroll, .counter = counter };
    }
    fn span(source: []const u8, sub: []const u8) ?Span {
        const a = @intFromPtr(source.ptr);
        const b = @intFromPtr(sub.ptr);
        if (b < a or b - a > source.len or sub.len > source.len - (b - a) or sub.len == 0) return null;
        return .{ .start = b - a, .end = b - a + sub.len };
    }
    fn enroll(ptr: *anyopaque, raw_guards: []const media.GuardedQuery, raw_leaf: []const u8, flat: usize) error{ UnprovedLinkedContainer, OutOfMemory }!void {
        const self: *Plan = @ptrCast(@alignCast(ptr));
        const id = self.curr orelse return error.UnprovedLinkedContainer;
        if (self.marks.items.len == 4096) return error.UnprovedLinkedContainer;
        if (self.marks.getLastOrNull()) |previous| {
            if (flat <= previous.flat or id.ordinal < previous.source.ordinal) return error.UnprovedLinkedContainer;
        }
        if (raw_guards.len == 0 or raw_guards.len > media.max_linked_guard_depth) return error.UnprovedLinkedContainer;
        const leaf = span(self.current_body, raw_leaf) orelse return error.UnprovedLinkedContainer;
        var result: Guard = .{ .source = id, .leaf = leaf, .flat = flat };
        var prior: Span = .{ .start = id.preamble, .end = id.total_len };
        for (raw_guards) |raw_guard| {
            const guard = span(self.current_body, raw_guard.whole) orelse return error.UnprovedLinkedContainer;
            const condition = span(self.current_body, raw_guard.prelude) orelse return error.UnprovedLinkedContainer;
            if (guard.start < prior.start or guard.end > prior.end or condition.start <= guard.start or condition.end >= leaf.start or
                leaf.end >= guard.end or leaf.start >= leaf.end) return error.UnprovedLinkedContainer;
            if (result.count != 0 and (guard.start == prior.start or guard.end == prior.end)) return error.UnprovedLinkedContainer;
            const query = values.parse(raw_guard.prelude) orelse return error.UnprovedLinkedContainer;
            // Never erase a name while borrowing an unnamed witness.
            if (query.name != null) return error.UnprovedLinkedContainer;
            result.scopes[result.count] = .{ .span = guard, .query = query };
            result.count += 1;
            prior = guard;
        }
        try self.marks.append(self.a, result);
    }

    fn counter(ptr: *anyopaque, raw_name: []const u8, body: []const u8, whole: []const u8) error{ UnprovedCounterStyle, OutOfMemory }!void {
        const self: *Plan = @ptrCast(@alignCast(ptr));
        const id = self.curr orelse return error.UnprovedCounterStyle;
        const original = span(self.current_body, whole) orelse return error.UnprovedCounterStyle;
        const name = unpad(raw_name);
        if (self.counters.items.len == 8 or !unusedSimpleName(name) or !isSimplePaddedDecimal(body)) return error.UnprovedCounterStyle;
        for (self.counters.items) |prior| if (std.mem.eql(u8, name, prior.name)) return error.UnprovedCounterStyle;
        try self.counters.append(self.a, .{ .source = id, .original = original, .name = try self.a.dupe(u8, name) });
    }

    pub fn certifyCounters(self: *const Plan, compiler: []const u8, inline_styles: []const []const u8, registrations: []const cascade.RegisteredProperties.Registration) !?Digest {
        if (self.counters.items.len == 0) return null;
        if (self.curr != null) return error.UnprovedCounterStyle;
        var proof: std.crypto.hash.sha2.Sha256 = .init(.{});
        proof.update("unreferenced-linked-padded-counter-style/v1");
        for (self.counters.items) |item| {
            var remaining = unpad(compiler);
            while (remaining.len != 0) {
                const rule = cascade.findRule(remaining) catch return error.UnprovedCounterStyle;
                if (canName(remaining[rule.open + 1 .. rule.close], item.name)) return error.UnprovedCounterStyle;
                remaining = unpad(remaining[rule.close + 1 ..]);
            }
            for (inline_styles) |raw| if (canName(raw, item.name)) return error.UnprovedCounterStyle;
            for (registrations) |reg| if (reg.initial) |value| if (canName(value, item.name)) return error.UnprovedCounterStyle;
            proof.update(&item.source.path_sha);
            proof.update(&item.source.body_sha);
            for ([_]usize{ item.source.ordinal, item.original.start, item.original.end }) |n| {
                var encoded: [8]u8 = undefined;
                std.mem.writeInt(u64, &encoded, n, .little);
                proof.update(&encoded);
            }
        }
        return proof.finalResult();
    }

    pub fn offsets(self: *const Plan) ![]certified.RetainedOffset {
        const o = try self.a.alloc(certified.RetainedOffset, self.marks.items.len);
        for (self.marks.items, o) |mark, *out| out.* = .{ .flat_offset = mark.flat };
        return o;
    }
};

test "counter definition holds until admitted rule tokens, inline and defaults prove no references" {
    const raw = "@counter-style meterpad{system:extends decimal;pad:2 '0'}";
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var plan: Plan = .{ .a = arena.allocator() };
    try plan.begin(0, "/base.css", 0, raw);
    try plan.sink().counter(&plan, "meterpad", "system:extends decimal;pad:2 '0'", raw);
    try plan.end();
    try std.testing.expect(!unusedSimpleName("decimal"));
    try std.testing.expect(!unusedSimpleName("DISCLOSURE-OPEN"));
    try std.testing.expect((try plan.certifyCounters("p{padding:4px;color:green}", &.{}, &.{})) != null);
    try std.testing.expectError(error.UnprovedCounterStyle, plan.certifyCounters("p{list-style:meterpad}", &.{}, &.{}));
    try std.testing.expectError(error.UnprovedCounterStyle, plan.certifyCounters("p{--name:meterpad;color:green}", &.{}, &.{}));
    try std.testing.expectError(error.UnprovedCounterStyle, plan.certifyCounters("p{content:attr(data-style)}", &.{}, &.{}));
    try std.testing.expectError(error.UnprovedCounterStyle, plan.certifyCounters("p{list-style:\\6d eterpad}", &.{}, &.{}));
    try std.testing.expectError(error.UnprovedCounterStyle, plan.certifyCounters("p{color:green}", &.{"--name:meterpad"}, &.{}));
    try std.testing.expectError(error.UnprovedCounterStyle, plan.certifyCounters("p{color:green}", &.{}, &.{.{ .name = "--style", .syntax = .universal, .inherits = true, .initial = "meterpad" }}));
}
