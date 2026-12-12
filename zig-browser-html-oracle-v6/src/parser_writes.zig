const std = @import("std");
const browser = @import("browser_tree.zig");
const vm = @import("js_vm");
const Writer = browser.parser_write_host.Adapter(vm);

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
