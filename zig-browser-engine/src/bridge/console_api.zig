//! `console` (Console Standard). Every message goes to the log of the host and, when a client listens,
//! to it with the values themselves.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const console_mod = @import("../console.zig");
const host_fn_mod = @import("host_fn.zig");
const performance = @import("performance.zig");

const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const Bridge = bridge_mod.Bridge;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// Chrome's names in `Runtime.consoleAPICalled`.
pub const Kind = enum { log, debug, info, @"error", warning, dir, dirxml, table, trace, clear, startGroup, startGroupCollapsed, endGroup, assert, count, timeEnd };

/// A page that makes up more labels than this gets no counts and timers for them.
const max_labels = 1024;
const max_label_bytes = 1024;

/// The counts and timers of a document, by label.
pub const Labels = struct {
    counts: std.StringHashMapUnmanaged(u64) = .empty,
    /// When each began.
    timers: std.StringHashMapUnmanaged(f64) = .empty,

    pub fn clear(self: *Labels, allocator: std.mem.Allocator) void {
        clearMap(&self.counts, allocator);
        clearMap(&self.timers, allocator);
    }

    pub fn deinit(self: *Labels, allocator: std.mem.Allocator) void {
        self.clear(allocator);
        self.counts.deinit(allocator);
        self.timers.deinit(allocator);
    }

    fn clearMap(map: anytype, allocator: std.mem.Allocator) void {
        var keys = map.keyIterator();
        while (keys.next()) |key| allocator.free(key.*);
        map.clearRetainingCapacity();
    }

    fn remove(map: anytype, allocator: std.mem.Allocator, label: []const u8) void {
        if (map.fetchRemove(label)) |gone| allocator.free(gone.key);
    }

    /// Null when there is no room for another label.
    fn place(map: anytype, allocator: std.mem.Allocator, label: []const u8) !?@TypeOf(map.*).GetOrPutResult {
        if (!map.contains(label) and (map.count() >= max_labels or label.len > max_label_bytes)) return null;
        try map.ensureUnusedCapacity(allocator, 1);
        const own = try allocator.dupe(u8, label);
        const found = map.getOrPutAssumeCapacity(own);
        if (found.found_existing) allocator.free(own);
        return found;
    }
};

const Call = struct { vm: *Vm, bridge: *Bridge, args: []const Value };
const Method = struct { []const u8, *const fn (Call) anyerror!void };

const methods = [_]Method{
    .{ "assert", assert },
    .{ "clear", clear },
    .{ "count", count },
    .{ "countReset", countReset },
    .{ "debug", says(.debug, null) },
    .{ "dir", says(.dir, null) },
    .{ "dirxml", says(.dirxml, null) },
    .{ "error", says(.@"error", null) },
    .{ "group", says(.startGroup, "console.group") },
    .{ "groupCollapsed", says(.startGroupCollapsed, "console.groupCollapsed") },
    .{ "groupEnd", groupEnd },
    .{ "info", says(.info, null) },
    .{ "log", says(.log, null) },
    // There is no profiler and no timeline that these could mark.
    .{ "profile", nothing },
    .{ "profileEnd", nothing },
    .{ "table", says(.table, null) },
    .{ "time", time },
    .{ "timeEnd", timeEnd },
    .{ "timeLog", timeLog },
    .{ "timeStamp", nothing },
    .{ "trace", says(.trace, "console.trace") },
    .{ "warn", says(.warning, null) },
};

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const console_obj = try vm.heap.newObject(vm.realm.object_proto);
    inline for (methods) |entry| try host_fn_mod.addHostMethod(vm, console_obj, entry[0], self, struct {
        fn call(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
            try entry[1](.{ .vm = vmFromOpaque(vm_p), .bridge = bridgeFromCtx(ctx), .args = args });
            return .undefined;
        }
    }.call);
    try vm.setGlobal("console", .{ .object = console_obj });
}

fn nothing(_: Call) !void {}

/// `default` is what Chrome says when there is nothing to say.
fn says(comptime kind: Kind, comptime default: ?[]const u8) fn (Call) anyerror!void {
    return struct {
        fn call(it: Call) !void {
            if (it.args.len == 0) if (default) |text| return sayText(it, kind, text);
            try say(it, kind, "", it.args);
        }
    }.call;
}

fn sayText(it: Call, kind: Kind, text: []const u8) !void {
    try say(it, kind, "", &.{.{ .string = try it.vm.heap.newString(text) }});
}

fn say(it: Call, kind: Kind, comptime prefix: []const u8, args: []const Value) !void {
    const allocator = it.bridge.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);
    try buf.appendSlice(allocator, prefix);
    for (args, 0..) |arg, i| {
        if (i > 0) try buf.append(allocator, ' ');
        try writeText(it, &buf, arg);
    }
    try it.vm.chargeElements(buf.items.len / 8 + args.len);
    try it.bridge.console.push(switch (kind) {
        .@"error", .assert => .err,
        .warning => .warn,
        .info => .info,
        else => .log,
    }, buf.items);
    try tell(it, kind, args);
}

fn tell(it: Call, kind: Kind, args: []const Value) !void {
    if (it.bridge.host.console_called) |call| try call(it.bridge.host.ctx, it.bridge, kind, args);
}

/// What cannot be made a string is described instead: no message of the console throws for that.
fn writeText(it: Call, buf: *std.ArrayList(u8), arg: Value) !void {
    const allocator = it.bridge.allocator;
    if (arg != .symbol) if (it.vm.valueToString(arg)) |text| {
        return buf.appendSlice(allocator, text.bytes);
    } else |err| {
        if (it.vm.mapNativeError(err) != error.JsException) return err;
        it.vm.thrown = null;
    };
    const text = try arg.formatAlloc(allocator);
    defer allocator.free(text);
    try buf.appendSlice(allocator, text);
}

fn assert(it: Call) !void {
    if (it.args.len > 0 and it.args[0].isTruthy()) return;
    if (it.args.len > 1) return say(it, .assert, "Assertion failed: ", it.args[1..]);
    const text: Value = .{ .string = try it.vm.heap.newString("console.assert") };
    try it.bridge.console.push(.err, "Assertion failed");
    try tell(it, .assert, &.{text});
}

/// The log of the host stays.
fn clear(it: Call) !void {
    try tell(it, .clear, &.{});
}

fn groupEnd(it: Call) !void {
    try tell(it, .endGroup, &.{.{ .string = try it.vm.heap.newString("console.groupEnd") }});
}

fn labelOf(it: Call) ![]const u8 {
    if (it.args.len == 0 or it.args[0] == .undefined) return "default";
    return (try it.vm.valueToString(it.args[0])).bytes;
}

fn sayFormat(it: Call, kind: Kind, comptime format: []const u8, values: anytype) !void {
    const text = try std.fmt.allocPrint(it.bridge.allocator, format, values);
    defer it.bridge.allocator.free(text);
    try sayText(it, kind, text);
}

fn count(it: Call) !void {
    const label = try labelOf(it);
    const found = try Labels.place(&it.bridge.console_labels.counts, it.bridge.allocator, label) orelse return;
    if (!found.found_existing) found.value_ptr.* = 0;
    found.value_ptr.* += 1;
    try sayFormat(it, .count, "{s}: {d}", .{ label, found.value_ptr.* });
}

fn countReset(it: Call) !void {
    const label = try labelOf(it);
    const known = it.bridge.console_labels.counts.getPtr(label) orelse return sayFormat(it, .warning, "Count for '{s}' does not exist", .{label});
    known.* = 0;
}

fn time(it: Call) !void {
    const label = try labelOf(it);
    const found = try Labels.place(&it.bridge.console_labels.timers, it.bridge.allocator, label) orelse return;
    if (found.found_existing) return sayFormat(it, .warning, "Timer '{s}' already exists", .{label});
    found.value_ptr.* = performance.current(it.bridge);
}

fn timeLog(it: Call) !void {
    const label = try labelOf(it);
    const began = it.bridge.console_labels.timers.get(label) orelse return noTimer(it, label);
    const text = try std.fmt.allocPrint(it.bridge.allocator, "{s}: {d} ms", .{ label, performance.current(it.bridge) - began });
    defer it.bridge.allocator.free(text);
    const values = try it.bridge.allocator.alloc(Value, @max(1, it.args.len));
    defer it.bridge.allocator.free(values);
    // Nothing is collected while this function runs.
    values[0] = .{ .string = try it.vm.heap.newString(text) };
    if (it.args.len > 1) @memcpy(values[1..], it.args[1..]);
    try say(it, .log, "", values);
}

fn timeEnd(it: Call) !void {
    const label = try labelOf(it);
    const timers = &it.bridge.console_labels.timers;
    const began = timers.get(label) orelse return noTimer(it, label);
    defer Labels.remove(timers, it.bridge.allocator, label);
    try sayFormat(it, .timeEnd, "{s}: {d} ms", .{ label, performance.current(it.bridge) - began });
}

fn noTimer(it: Call, label: []const u8) !void {
    try sayFormat(it, .warning, "Timer '{s}' does not exist", .{label});
}
