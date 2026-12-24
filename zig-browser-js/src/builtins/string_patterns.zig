//! The methods of `String.prototype` that take a pattern. An object with the right
//! method, such as a regular expression, does the work itself.

const common = @import("common.zig");
const regexp_builtins = @import("regexp.zig");
const replacement = @import("replacement.zig");
const string = @import("string.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;

/// The method of an object for `sym`, if there is one.
fn methodOf(vm: *Vm, pattern: Value, sym: *value.JsSymbol) Error!?Value {
    if (!pattern.isObjectLike()) return null;
    const method = try vm.getProperty(pattern, .{ .symbol = sym });
    if (method.isNullish()) return null;
    if (!method.isCallable()) return vm.throwJsError("TypeError", "Method of a pattern is not a function");
    return method;
}

fn requireValue(vm: *Vm, this: Value) Error!void {
    if (this.isNullish()) return vm.throwJsError("TypeError", "String method called on null or undefined");
}

/// Make a regular expression of the argument and call its method.
fn delegate(vm: *Vm, s: *value.JsString, pattern: Value, flags: []const u8, sym: *value.JsSymbol) Error!Value {
    const re = Value{ .regexp = try regexp_builtins.create(vm, pattern, flags) };
    return try vm.callValue(try vm.getProperty(re, .{ .symbol = sym }), re, &.{.{ .string = s }});
}

pub fn match(vm: *Vm, this: Value, args: []const Value) Error!Value {
    try requireValue(vm, this);
    if (try methodOf(vm, arg(args, 0), vm.sym_match)) |method| return try vm.callValue(method, args[0], &.{this});
    return try delegate(vm, try vm.valueToString(this), arg(args, 0), "", vm.sym_match);
}

pub fn matchAll(vm: *Vm, this: Value, args: []const Value) Error!Value {
    try requireValue(vm, this);
    try requireGlobal(vm, arg(args, 0));
    if (try methodOf(vm, arg(args, 0), vm.sym_match_all)) |method| return try vm.callValue(method, args[0], &.{this});
    return try delegate(vm, try vm.valueToString(this), arg(args, 0), "g", vm.sym_match_all);
}

pub fn search(vm: *Vm, this: Value, args: []const Value) Error!Value {
    try requireValue(vm, this);
    if (try methodOf(vm, arg(args, 0), vm.sym_search)) |method| return try vm.callValue(method, args[0], &.{this});
    return try delegate(vm, try vm.valueToString(this), arg(args, 0), "", vm.sym_search);
}

/// A regular expression for all matches has to have the flag `g`.
fn requireGlobal(vm: *Vm, pattern: Value) Error!void {
    if (!try string.isRegExp(vm, pattern)) return;
    const flags = try vm.getNamed(pattern, "flags");
    if (flags.isNullish()) return vm.throwJsError("TypeError", "Flags of a regular expression are missing");
    if (!regexp_builtins.hasFlag(try vm.valueToString(flags), 'g')) {
        return vm.throwJsError("TypeError", "Regular expression must have the flag g");
    }
}

pub fn replace(vm: *Vm, this: Value, args: []const Value) Error!Value {
    return try replaceText(vm, this, args, false);
}

pub fn replaceAll(vm: *Vm, this: Value, args: []const Value) Error!Value {
    return try replaceText(vm, this, args, true);
}

fn replaceText(vm: *Vm, this: Value, args: []const Value, all: bool) Error!Value {
    try requireValue(vm, this);
    if (all) try requireGlobal(vm, arg(args, 0));
    if (try methodOf(vm, arg(args, 0), vm.sym_replace)) |method| {
        return try vm.callHolding(.{}, method, args[0], &.{ this, arg(args, 1) });
    }
    const s = try vm.valueToString(this);
    const needle = try vm.valueToString(arg(args, 0));
    var by = arg(args, 1);
    if (!by.isCallable()) {
        const made = try vm.valueToString(by);
        by = .{ .string = made };
    }

    var out: replacement.Builder = .{ .vm = vm };
    defer out.deinit();
    const text = try vm.unitsOf(s);
    var done: usize = 0;
    var from: usize = 0;
    while (from <= s.len) {
        const at = try vm.indexOfText(s, from, needle) orelse break;
        try vm.chargeElements(common.copy_cost);
        try out.append(text.slice(done, at));
        if (by == .string) {
            const none: replacement.Values = .{};
            try replacement.expand(&out, try vm.unitsOf(by.string), text, at, try vm.unitsOf(needle), none);
        } else {
            const result = try vm.callHolding(.{ s, needle }, by, .undefined, &.{ .{ .string = needle }, common.number(at), .{ .string = s } });
            try out.appendString(try vm.valueToString(result));
        }
        done = at + needle.len;
        from = at + @max(needle.len, 1);
        if (!all) break;
    }
    if (done == 0 and out.bytes.items.len == 0) return .{ .string = s };
    try out.append(text.slice(done, s.len));
    return try out.finish();
}
