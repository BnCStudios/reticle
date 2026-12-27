//! What the last match leaves on `RegExp`: `$1` to `$9`, `lastMatch`, `input` and the
//! rest. As in V8, which does not check the receiver, and where all have a setter but
//! only that of `input` does something.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const regexp = @import("../regexp.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsString = value.JsString;
const Value = value.Value;
const Vm = vm_mod.Vm;
const native = common.native;

pub const LastMatch = struct {
    subject: ?*JsString = null,
    /// The subject too, until script sets it.
    input: ?*JsString = null,
    /// The whole match and the groups that have a property.
    captures: [10]regexp.Span = @splat(.{}),
    last_group: regexp.Span = .{},

    pub fn note(self: *LastMatch, subject: *JsString, m: regexp.Match) void {
        self.subject = subject;
        self.input = subject;
        const count = @min(m.captures.len, self.captures.len);
        @memcpy(self.captures[0..count], m.captures[0..count]);
        @memset(self.captures[count..], .{});
        self.last_group = if (m.captures.len > 1) m.captures[m.captures.len - 1] else .{};
    }
};

pub fn install(vm: *Vm) Error!void {
    for ([_][]const u8{ "input", "$_" }) |name| try accessor(vm, name, getInput, setInput);
    inline for (.{
        .{ "lastMatch", "$&", part(.match) },
        .{ "lastParen", "$+", part(.last_group) },
        .{ "leftContext", "$`", part(.before) },
        .{ "rightContext", "$'", part(.after) },
    }) |p| {
        for ([_][]const u8{ p[0], p[1] }) |name| try accessor(vm, name, p[2], ignore);
    }
    inline for (1..10) |n| try accessor(vm, std.fmt.comptimePrint("${d}", .{n}), group(n), ignore);
}

fn accessor(vm: *Vm, name: []const u8, comptime get: common.Method, comptime set: common.Method) Error!void {
    const alloc = vm.heap.alloc();
    const getter = try vm.heap.newBuiltin(try std.mem.concat(alloc, u8, &.{ "get ", name }), native(get), null, 0);
    const setter = try vm.heap.newBuiltin(try std.mem.concat(alloc, u8, &.{ "set ", name }), native(set), null, 1);
    _ = try (try install_fn.statics(vm, vm.realm.regexp_ctor)).defineProperty(alloc, name, .{
        .has_get = true,
        .getter = .{ .native_fn = getter },
        .has_set = true,
        .setter = .{ .native_fn = setter },
        .has_configurable = true,
        .configurable = true,
    });
}

fn part(comptime which: enum { match, last_group, before, after }) common.Method {
    return struct {
        fn get(vm: *Vm, _: Value, _: []const Value) Error!Value {
            const last = &vm.realm.last_match;
            const subject = last.subject orelse return try text(vm, .{});
            const whole = last.captures[0];
            return try text(vm, switch (which) {
                .match => whole,
                .last_group => last.last_group,
                .before => .{ .start = 0, .end = whole.start },
                .after => .{ .start = whole.end, .end = @intCast(subject.len) },
            });
        }
    }.get;
}

fn group(comptime n: usize) common.Method {
    return struct {
        fn get(vm: *Vm, _: Value, _: []const Value) Error!Value {
            return try text(vm, vm.realm.last_match.captures[n]);
        }
    }.get;
}

fn text(vm: *Vm, span: regexp.Span) Error!Value {
    if (!span.isMatched()) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.substring(vm.realm.last_match.subject.?, span.start, span.end) };
}

fn getInput(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return .{ .string = vm.realm.last_match.input orelse try vm.heap.newString("") };
}

fn setInput(vm: *Vm, _: Value, args: []const Value) Error!Value {
    vm.realm.last_match.input = try vm.valueToString(common.arg(args, 0));
    return .undefined;
}

fn ignore(_: *Vm, _: Value, _: []const Value) Error!Value {
    return .undefined;
}
