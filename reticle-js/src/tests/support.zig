const std = @import("std");
const js = @import("../root.zig");

const testing = std.testing;

pub fn evalNum(alloc: std.mem.Allocator, src: []const u8) !f64 {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(src);
    try testing.expect(res == .number);
    return res.number;
}

pub fn evalStr(alloc: std.mem.Allocator, src: []const u8, expected: []const u8) !void {
    var eng = try js.Engine.init(alloc, .{});
    defer eng.deinit();
    const res = try eng.eval(src);
    try testing.expect(res == .string);
    try testing.expectEqualStrings(expected, res.string.bytes);
}

/// Like `expectScripts`, in an engine as a page gets it. `t(f)` names the class of what `f` throws.
pub const Case = struct { []const u8, []const u8 };

pub fn expectAll(cases: []const Case) !void {
    var failed = false;
    for (cases) |case| {
        const source, const expected = case;
        var vm = try js.vm.Vm.init(testing.allocator, .{});
        defer vm.deinit();
        _ = try vm.eval("function t(f) { try { f(); } catch (e) { return e.name || String(e); } return 'none'; }");
        const actual = try scriptText(&vm, source);
        if (std.mem.eql(u8, expected, actual)) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ source, expected, actual });
        failed = true;
    }
    try testing.expect(!failed);
}

/// What `source` evaluates to as text, or what it throws.
pub fn scriptText(vm: *js.vm.Vm, source: []const u8) ![]const u8 {
    const result = vm.eval(source) catch |err| {
        const thrown = vm.thrown orelse return @errorName(err);
        return (try vm.valueToString(thrown)).bytes;
    };
    return (try vm.valueToString(result)).bytes;
}

/// Evaluate each source by itself, with code from strings allowed, and compare the result as text.
pub fn expectScripts(cases: []const struct { []const u8, []const u8 }) !void {
    var failed = false;
    for (cases) |case| {
        const source, const expected = case;
        var vm = try js.vm.Vm.init(testing.allocator, .{});
        defer vm.deinit();
        vm.realm.code_policy = .always;
        const actual = try scriptText(&vm, source);
        if (std.mem.eql(u8, expected, actual)) continue;
        std.debug.print("{s}\n  expected {s}\n  got      {s}\n", .{ source, expected, actual });
        failed = true;
    }
    try testing.expect(!failed);
}
