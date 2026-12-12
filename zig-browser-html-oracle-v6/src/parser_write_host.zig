//! Shared bounded primitive writer for the live parser input stream. No DOM
//! callback, resource request, retained realm or event capability.
const std = @import("std");

pub fn Adapter(comptime vm: type) type {
    return struct {
        const Self = @This();
        state: vm.State = .{},
        staged: [16 * 1024]u8 = undefined,
        len: usize = 0,

        pub fn run(ctx: *anyopaque, script: []const u8) ![]const u8 {
            const self: *Self = @ptrCast(@alignCast(ctx));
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

        pub fn call(ctx: *anyopaque, path: []const u8, args: []const vm.Value, view: vm.View) ?vm.Value {
            const self: *Self = @ptrCast(@alignCast(ctx));
            return self.stage(path, args, view);
        }

        pub fn stage(self: *Self, path: []const u8, args: []const vm.Value, view: ?vm.View) ?vm.Value {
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
    };
}
