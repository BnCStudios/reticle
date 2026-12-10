const std = @import("std");
const browser = @import("browser_tree.zig");
const vm = @import("js_vm");

/// Explicit offline scripting profile. Its only web API is synchronous
/// document.write and document.writeln with strings. Unimplemented host calls refuse the snapshot;
/// no I/O, DOM mutation, or successful partial tree is exposed.
pub fn observe(allocator: std.mem.Allocator, source: []const u8, limits: browser.Limits) !browser.DocumentObservation {
    const writer = try allocator.create(Writer);
    writer.* = .{};
    return browser.observeDocumentWithParserWrites(allocator, source, limits, .{ .ctx = writer, .run = Writer.run });
}

const Writer = struct {
    state: vm.State = .{},
    staged: [16 * 1024]u8 = undefined,
    len: usize = 0,

    fn run(ctx: *anyopaque, script: []const u8) ![]const u8 {
        const self: *Writer = @ptrCast(@alignCast(ctx));
        self.len = 0;
        self.state = .{};
        _ = try self.state.run(script, .{ .ctx = self, .call = call });
        // No document/host reads or cross-script globals. This makes staged
        // writes observationally equivalent in this subset even when the
        // inserted stream contains another script. Reject shared bindings or
        // possible ambient heap effects rather than simulate reentrant JS.
        if (self.state.len != 0 or self.state.objects.object_count != 0) return error.UnsupportedParserScriptEffects;
        return self.staged[0..self.len];
    }

    fn call(ctx: *anyopaque, path: []const u8, args: []const vm.Value) ?vm.Value {
        const self: *Writer = @ptrCast(@alignCast(ctx));
        const linefeed = std.mem.eql(u8, path, "document.writeln");
        if (!linefeed and !std.mem.eql(u8, path, "document.write")) return null;
        const extra: usize = @intFromBool(linefeed);
        if (self.len > self.staged.len - extra) return null;
        var remaining = self.staged.len - extra - self.len;
        for (args) |*arg| {
            if (arg.* != .string) return null;
            const value = arg.string.utf8() catch return null;
            if (value.len > remaining) return null;
            remaining -= value.len;
        }
        for (args) |*arg| {
            const value = arg.string.utf8() catch unreachable;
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
