const std = @import("std");
const browser = @import("browser_tree.zig");
const vm = @import("js_vm");

/// Explicit offline scripting profile. Its only web API is synchronous
/// document.write and document.writeln with bounded primitive conversions.
/// Unimplemented host calls refuse the snapshot;
/// no I/O, DOM mutation, or successful partial tree is exposed.
pub fn observe(allocator: std.mem.Allocator, source: []const u8, limits: browser.Limits) !browser.DocumentObservation {
    const writer = try allocator.create(Writer);
    defer allocator.destroy(writer);
    writer.* = .{};
    return browser.observeDocumentWithParserWrites(allocator, source, limits, .{ .ctx = writer, .run = Writer.run });
}

pub fn locate(allocator: std.mem.Allocator, source: []const u8, limits: browser.Limits) ![]browser.LocatedRow {
    const writer = try allocator.create(Writer);
    defer allocator.destroy(writer);
    writer.* = .{};
    return browser.locateDocumentWithParserWrites(allocator, source, limits, .{ .ctx = writer, .run = Writer.run });
}

const Writer = struct {
    state: vm.State = .{},
    staged: [16 * 1024]u8 = undefined,
    len: usize = 0,

    fn run(ctx: *anyopaque, script: []const u8) ![]const u8 {
        const self: *Writer = @ptrCast(@alignCast(ctx));
        self.len = 0;
        self.state = .{};
        _ = try self.state.run(script, .{ .ctx = self, .call_with_view = call });
        // No document/host reads or cross-script globals. This makes staged
        // writes observationally equivalent in this subset even when the
        // inserted stream contains another script. Reject shared bindings or
        // possible ambient heap effects rather than simulate reentrant JS.
        if (self.state.len != 0 or self.state.objects.object_count != 0) return error.UnsupportedParserScriptEffects;
        return self.staged[0..self.len];
    }

    fn call(ctx: *anyopaque, path: []const u8, args: []const vm.Value, view: vm.View) ?vm.Value {
        const self: *Writer = @ptrCast(@alignCast(ctx));
        return self.stage(path, args, view);
    }

    fn stage(self: *Writer, path: []const u8, args: []const vm.Value, view: ?vm.View) ?vm.Value {
        const linefeed = std.mem.eql(u8, path, "document.writeln");
        if (!linefeed and !std.mem.eql(u8, path, "document.write")) return null;
        const extra: usize = @intFromBool(linefeed);
        if (self.len > self.staged.len - extra) return null;
        var remaining = self.staged.len - extra - self.len;
        var numeric: vm.String = undefined;
        var bigint_decimal: [vm.bigint_decimal_capacity]u8 = undefined;
        for (args) |*arg| {
            const value = writePrimitive(arg, view, &numeric, &bigint_decimal) orelse return null;
            if (value.len > remaining) return null;
            remaining -= value.len;
        }
        for (args) |*arg| {
            const value = writePrimitive(arg, view, &numeric, &bigint_decimal) orelse unreachable;
            @memcpy(self.staged[self.len..][0..value.len], value);
            self.len += value.len;
        }
        if (linefeed) {
            self.staged[self.len] = '\n';
            self.len += 1;
        }
        return .undefined;
    }
};

/// Web IDL DOMString converts these primitives via ECMAScript ToString.
/// Every Number uses the VM's decimal formatter rather than a second approximation.
/// Objects and symbols still require separate host/user-code semantics.
fn writePrimitive(arg: *const vm.Value, view: ?vm.View, numeric: *vm.String, bigint_decimal: []u8) ?[]const u8 {
    return switch (arg.*) {
        .string => arg.string.utf8() catch null,
        .undefined => "undefined",
        .null => "null",
        .boolean => |value| if (value) "true" else "false",
        .number => |value| blk: {
            numeric.* = vm.formatDecimalNumber(value) catch break :blk null;
            break :blk numeric.utf8() catch null;
        },
        .bigint => (view orelse return null).formatBigInt(arg.*, bigint_decimal) catch null,
        else => null,
    };
}

test "document.write primitive conversion uses the live parser insertion stream" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = "<!doctype html><body><script>document.write('<p title=\"', true, null, undefined, '\">');" ++
        "document.writeln(false,-19,-0,0/0,1/0,-1/0);document.write('</p>')</script><p>later</p>";
    const result = try observe(a, source, .{});
    var found: usize = 0;
    for (result.rows) |row| {
        if (row.kind == .element and row.attributes.len == 1) {
            try std.testing.expectEqualStrings("p", row.value);
            try std.testing.expectEqualStrings("title", row.attributes[0].name);
            try std.testing.expectEqualStrings("truenullundefined", row.attributes[0].value);
            found += 1;
        }
        if (row.kind == .text and std.mem.eql(u8, row.value, "false-190NaNInfinity-Infinity\n")) found += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), found);
}

test "document.write preflights all conversions and bytes before appending anything" {
    const allocator = std.testing.allocator;
    const w = try allocator.create(Writer);
    defer allocator.destroy(w);
    w.* = .{};
    @memset(&w.staged, 'x');
    w.len = w.staged.len - 4;
    const prior_len = w.len;
    try std.testing.expect(w.stage("document.writeln", &.{.{ .boolean = true }}, null) == null);
    try std.testing.expect(w.stage("document.write", &.{ .{ .boolean = true }, .{ .symbol = 1 } }, null) == null);
    try std.testing.expectEqual(prior_len, w.len);
    try std.testing.expectEqualStrings("xxxx", w.staged[prior_len..]);
    try std.testing.expect(w.stage("document.write", &.{.{ .boolean = true }}, null) != null);
    try std.testing.expectEqual(w.staged.len, w.len);
    try std.testing.expectEqualStrings("true", w.staged[prior_len..]);
}

test "parser writes share decimal Number conversion including exponent thresholds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const body = "<!doctype html><body><script>document.write('<p>',1.5,'|',0.1+0.2,'|',1e-6);document.write('|',1e-7,'|',1e21,'|',1e20);document.write('|',-0,'|',9007199254740992,'</p>')</script>";
    const result = try observe(a, body, .{});
    for (result.rows) |row| {
        if (row.kind == .text and std.mem.eql(u8, row.value, "1.5|0.30000000000000004|0.000001|1e-7|1e+21|100000000000000000000|0|9007199254740992")) return;
    }
    return error.TestUnexpectedResult;
}

test "parser writes BigInt arguments synchronously without exposing transaction values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const body = "<!doctype html><body><script>document.write('<p>',123456789012345678901234567890n,'|');" ++
        "document.writeln(-(2n**100n),'|',0n,'</p>')</script>";
    const result = try observe(a, body, .{});
    for (result.rows) |row| {
        if (row.kind == .text and std.mem.eql(u8, row.value, "123456789012345678901234567890|-1267650600228229401496703205376|0")) return;
    }
    return error.TestUnexpectedResult;
}

test "overlength BigInt parser write leaves previous staged bytes unchanged" {
    const a = std.testing.allocator;
    const writer = try a.create(Writer);
    defer a.destroy(writer);
    writer.* = .{};
    @memset(&writer.staged, 'x');
    writer.len = writer.staged.len - 5;
    const prior = writer.len;
    try std.testing.expectError(error.HostRejected, writer.state.run("document.write('p',12345678901234567890n)", .{
        .ctx = writer,
        .call_with_view = Writer.call,
    }));
    try std.testing.expectEqual(prior, writer.len);
    try std.testing.expectEqualStrings("xxxxx", writer.staged[prior..]);
}
