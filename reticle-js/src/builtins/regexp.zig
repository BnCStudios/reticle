//! `RegExp`, the accessors for its flags, and `exec`.

const std = @import("std");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const objects = @import("../vm/objects.zig");
const regexp = @import("../regexp.zig");
const statics = @import("regexp_statics.zig");
const string = @import("string.zig");
const symbols = @import("regexp_symbols.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsString = value.JsString;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

/// The properties that `flags` reads, in this order, and their letters.
const flag_getters = [_]struct { []const u8, u8, value.NativeFnPtr }{
    .{ "hasIndices", 'd', flagGetter("has_indices") },
    .{ "global", 'g', flagGetter("global") },
    .{ "ignoreCase", 'i', flagGetter("ignore_case") },
    .{ "multiline", 'm', flagGetter("multiline") },
    .{ "dotAll", 's', flagGetter("dot_all") },
    .{ "unicode", 'u', flagGetter("unicode") },
    .{ "unicodeSets", 'v', flagGetter("unicode_sets") },
    .{ "sticky", 'y', flagGetter("sticky") },
};

pub fn install(vm: *Vm) Error!void {
    const proto = vm.realm.regexp_proto;
    // `isPlain` looks for these where they are put here.
    try install_fn.method(vm, proto, "exec", 1, native(exec));
    try install_fn.getter(vm, proto, "flags", native(getFlags));
    for (flag_getters) |getter| try install_fn.getter(vm, proto, getter[0], getter[2]);
    vm.realm.regexp_ctor = try install_fn.constructor(vm, "RegExp", 2, construct, proto);

    try install_fn.getter(vm, proto, "source", native(getSource));
    try install_fn.method(vm, proto, "test", 1, native(testText));
    try install_fn.method(vm, proto, "toString", 0, native(toString));
    try install_fn.method(vm, proto, "compile", 2, native(recompile));
    try install_fn.species(vm, vm.realm.regexp_ctor);
    try statics.install(vm);
    try install_fn.method(vm, try install_fn.statics(vm, vm.realm.regexp_ctor), "escape", 1, native(escape));
    try symbols.install(vm);
}

/// Whether `val` is a regular expression for which script has changed nothing that
/// `exec`, `flags` and `constructor` depend on. The answers are then known.
pub fn isPlain(vm: *Vm, val: Value) bool {
    if (val != .regexp) return false;
    const own = val.regexp.props.?;
    const proto = vm.realm.regexp_proto;
    if (own.proto != proto or own.props.items.len != 1 or own.symbol_props.items.len != 0) return false;
    const props = proto.props.items;
    if (props.len < flag_getters.len + 3) return false;
    if (!isNative(props[0].val, native(exec)) or !isNative(props[1].getter(), native(getFlags))) return false;
    for (props[2..][0..flag_getters.len], flag_getters) |*prop, getter| {
        if (!isNative(prop.getter(), getter[2])) return false;
    }
    const ctor = props[flag_getters.len + 2];
    if (ctor.val != .native_fn or ctor.val.native_fn != vm.realm.regexp_ctor) return false;
    const symbol_props = vm.realm.regexp_ctor.props.?.symbol_props.items;
    return symbol_props.len > 0 and symbol_props[0].sym == vm.sym_species and isNative(symbol_props[0].getter, common.returnThis);
}

fn isNative(val: ?Value, func: value.NativeFnPtr) bool {
    const f = val orelse return false;
    return f == .native_fn and f.native_fn.func == func;
}

// Making one

/// ECMA-262 `RegExpCreate`.
pub fn create(vm: *Vm, pattern: Value, flags: []const u8) Error!*value.JsRegExp {
    const text = if (pattern == .undefined) "" else (try vm.valueToString(pattern)).bytes;
    return try vm.newRegExp(text, flags);
}

fn construct(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = common.vmFromOpaque(vm_ptr);
    const new_target = instances.takeNewTarget(vm);
    var pattern = arg(args, 0);
    var flags = arg(args, 1);
    const is_regexp = try string.isRegExp(vm, pattern);
    if (new_target == .undefined and is_regexp and flags == .undefined) {
        const ctor = try vm.getNamed(pattern, "constructor");
        if (ctor == .native_fn and ctor.native_fn == vm.realm.regexp_ctor) return pattern;
    }
    if (pattern == .regexp) {
        const from = pattern.regexp;
        if (flags == .undefined) flags = .{ .string = try vm.heap.newString(from.flags_str) };
        pattern = .{ .string = try vm.heap.newString(from.source) };
    } else if (is_regexp) {
        const from = pattern;
        pattern = try vm.getNamed(from, "source");
        if (flags == .undefined) flags = try vm.getNamed(from, "flags");
    }
    const proto = try instances.instanceProto(vm, new_target, .regexp_proto);
    const source = if (pattern == .undefined) "" else (try vm.valueToString(pattern)).bytes;
    const flag_text = if (flags == .undefined) "" else (try vm.valueToString(flags)).bytes;
    const re = Value{ .regexp = try vm.newRegExp(source, flag_text) };
    try instances.setInstanceProto(vm, re, proto);
    return re;
}

/// `RegExp.prototype.compile` of Annex B.
fn recompile(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const re = try need(vm, this);
    var pattern = arg(args, 0);
    var flags = arg(args, 1);
    if (pattern == .regexp) {
        if (flags != .undefined) return vm.throwJsError("TypeError", "Flags are not allowed with a regular expression");
        const from = pattern.regexp;
        pattern = .{ .string = try vm.heap.newString(from.source) };
        flags = .{ .string = try vm.heap.newString(from.flags_str) };
    }
    const source = if (pattern == .undefined) "" else (try vm.valueToString(pattern)).bytes;
    const flag_text = if (flags == .undefined) "" else (try vm.valueToString(flags)).bytes;
    const made = try vm.newRegExp(source, flag_text);
    re.source = made.source;
    re.flags_str = made.flags_str;
    re.compiled = made.compiled;
    try setLastIndex(vm, this, 0);
    return this;
}

/// `RegExp.escape`
fn escape(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const s = arg(args, 0);
    if (s != .string) return vm.throwJsError("TypeError", "RegExp.escape needs a string");
    const bytes = s.string.bytes;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    try vm.chargeText(bytes.len);
    var i: usize = 0;
    while (i < bytes.len) {
        const len = value.string.charLen(bytes[i..]);
        const char = bytes[i..][0..len];
        const code = value.string.decode(char).cp.?;
        var buf: [16]u8 = undefined;
        const text: []const u8 = switch (code) {
            '^', '$', '\\', '.', '*', '+', '?', '(', ')', '[', ']', '{', '}', '|', '/' => &.{ '\\', char[0] },
            '\t' => "\\t",
            '\n' => "\\n",
            0x0B => "\\v",
            0x0C => "\\f",
            '\r' => "\\r",
            // The first could end an escape that comes before it.
            '0'...'9', 'a'...'z', 'A'...'Z' => if (i == 0) hex(&buf, code) else char,
            ',', '-', '=', '<', '>', '#', '&', '!', '%', ':', ';', '@', '~', '\'', '`', '"', ' ' => hex(&buf, code),
            0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF => hex(&buf, code),
            0xD800...0xDFFF => hex(&buf, code),
            else => char,
        };
        try string.appendText(vm, &out, text);
        i += len;
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

fn hex(buf: *[16]u8, code: u21) []const u8 {
    if (code < 0x100) return std.fmt.bufPrint(buf, "\\x{x:0>2}", .{code}) catch unreachable;
    return std.fmt.bufPrint(buf, "\\u{x:0>4}", .{code}) catch unreachable;
}

// Accessors

fn need(vm: *Vm, this: Value) Error!*value.JsRegExp {
    if (this == .regexp) return this.regexp;
    return vm.throwJsError("TypeError", "Receiver is not a RegExp");
}

fn needObject(vm: *Vm, this: Value) Error!void {
    if (!this.isObjectLike()) return vm.throwJsError("TypeError", "Receiver is not an object");
}

/// The prototype is no regular expression, but asking it is allowed.
fn isPrototype(vm: *const Vm, this: Value) bool {
    return this == .object and this.object == vm.realm.regexp_proto;
}

fn flagGetter(comptime field: []const u8) value.NativeFnPtr {
    return native(struct {
        fn get(vm: *Vm, this: Value, _: []const Value) Error!Value {
            if (isPrototype(vm, this)) return .undefined;
            const re = try need(vm, this);
            return .{ .bool_val = @field(re.compiled.flags, field) };
        }
    }.get);
}

fn getFlags(vm: *Vm, this: Value, _: []const Value) Error!Value {
    try needObject(vm, this);
    var buf: [flag_getters.len]u8 = undefined;
    var len: usize = 0;
    for (flag_getters) |getter| {
        if (!(try vm.getNamed(this, getter[0])).isTruthy()) continue;
        buf[len] = getter[1];
        len += 1;
    }
    return .{ .string = try vm.heap.newString(buf[0..len]) };
}

fn getSource(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const text = if (isPrototype(vm, this)) "(?:)" else (try need(vm, this)).source;
    return .{ .string = try vm.heap.newString(text) };
}

fn toString(vm: *Vm, this: Value, _: []const Value) Error!Value {
    try needObject(vm, this);
    const source = try vm.valueToString(try vm.getNamed(this, "source"));
    const flags = try vm.valueToString(try vm.getNamed(this, "flags"));
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    for ([_][]const u8{ "/", source.bytes, "/", flags.bytes }) |part| try string.appendText(vm, &out, part);
    return .{ .string = try vm.heap.newString(out.items) };
}

/// The flags as script sees them.
pub fn flagsOf(vm: *Vm, re: Value) Error!*JsString {
    if (isPlain(vm, re)) return try vm.heap.newString(re.regexp.flags_str);
    return try vm.valueToString(try vm.getNamed(re, "flags"));
}

pub fn hasFlag(flags: *const JsString, flag: u8) bool {
    return std.mem.indexOfScalar(u8, flags.bytes, flag) != null;
}

// `lastIndex`

/// ECMA-262 `ToLength`.
pub fn toLength(vm: *Vm, val: Value) Error!usize {
    const n = try vm.toIntegerOrInfinity(val);
    return @intFromFloat(std.math.clamp(n, 0, 9007199254740991));
}

pub fn lastIndexValue(vm: *Vm, re: Value) Error!Value {
    if (re == .regexp) return re.regexp.props.?.props.items[0].val;
    return try vm.getNamed(re, "lastIndex");
}

pub fn setLastIndexValue(vm: *Vm, re: Value, val: Value) Error!void {
    if (re == .regexp) {
        const props = re.regexp.props.?;
        const own = &props.props.items[0];
        if (own.writable and !props.frozen) {
            own.val = val;
            return;
        }
    } else if (try vm.setPropertyChecked(re, .{ .string = try vm.heap.newString("lastIndex") }, val, re)) return;
    return vm.throwJsError("TypeError", "lastIndex cannot be changed");
}

pub fn setLastIndex(vm: *Vm, re: Value, index: usize) Error!void {
    try setLastIndexValue(vm, re, common.number(index));
}

/// ECMA-262 `AdvanceStringIndex`.
pub fn advance(units: value.string.Units, index: usize, unicode: bool) usize {
    if (unicode and index < units.len() and units.codePointAt(index) > 0xFFFF) return index + 2;
    return index + 1;
}

// `exec`

/// ECMA-262 `RegExpBuiltinExec` up to where it makes an object. The caller frees the
/// match with `vm.backing`.
pub fn execMatch(vm: *Vm, re: *value.JsRegExp, s: *JsString) Error!?regexp.Match {
    const this = Value{ .regexp = re };
    var from = try toLength(vm, try lastIndexValue(vm, this));
    // That can have run script, which can have changed the pattern.
    const flags = re.compiled.flags;
    const keeps_index = flags.global or flags.sticky;
    if (!keeps_index) from = 0;
    const m = if (from > s.len) null else try findFrom(vm, re, s, try vm.unitsOf(s), from, flags.sticky);
    if (m == null) {
        if (keeps_index) try setLastIndex(vm, this, 0);
        return null;
    }
    errdefer m.?.deinit(vm.backing);
    if (keeps_index) try setLastIndex(vm, this, m.?.end);
    return m;
}

/// The first match from `from` on, or only one that starts there. With the flag `u`
/// that is never between the halves of a pair. `units` are those of `s`.
pub fn findFrom(vm: *Vm, re: *const value.JsRegExp, s: *JsString, units: value.string.Units, from: usize, only_here: bool) Error!?regexp.Match {
    const m = try findUnnoted(vm, re, units, from, only_here) orelse return null;
    vm.realm.last_match.note(s, m);
    return m;
}

/// `findFrom` for a match that `RegExp.$1` and the rest may not have to know of.
pub fn findUnnoted(vm: *Vm, re: *const value.JsRegExp, units: value.string.Units, from: usize, only_here: bool) Error!?regexp.Match {
    const inside = re.compiled.flags.readsPairs() and from > 0 and from < units.len() and units.codePointAt(from - 1) > 0xFFFF;
    return try vm.execRegExp(re, units, from - @intFromBool(inside), only_here);
}

/// ECMA-262 `RegExpExec`: an object or null.
pub fn execObject(vm: *Vm, re: Value, s: *JsString) Error!Value {
    if (!isPlain(vm, re)) {
        const method = try vm.getNamed(re, "exec");
        if (method.isCallable()) {
            const result = try vm.callValue(method, re, &.{.{ .string = s }});
            if (result == .null_val or result.isObjectLike()) return result;
            return vm.throwJsError("TypeError", "exec returned neither an object nor null");
        }
    }
    return try execArray(vm, try need(vm, re), s);
}

fn execArray(vm: *Vm, re: *value.JsRegExp, s: *JsString) Error!Value {
    const m = try execMatch(vm, re, s) orelse return .null_val;
    defer m.deinit(vm.backing);
    return try matchArray(vm, re.compiled, s, m);
}

fn exec(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const re = try need(vm, this);
    return try execArray(vm, re, try vm.valueToString(arg(args, 0)));
}

fn testText(vm: *Vm, this: Value, args: []const Value) Error!Value {
    try needObject(vm, this);
    const s = try vm.valueToString(arg(args, 0));
    if (isPlain(vm, this)) {
        const m = try execMatch(vm, this.regexp, s) orelse return .{ .bool_val = false };
        m.deinit(vm.backing);
        return .{ .bool_val = true };
    }
    return .{ .bool_val = try execObject(vm, this, s) != .null_val };
}

fn matchArray(vm: *Vm, code: *const regexp.Compiled, s: *JsString, m: regexp.Match) Error!Value {
    const alloc = vm.heap.alloc();
    try vm.chargeElements(4 * budget.property_cost);
    const arr = try vm.heap.newArray();
    try arr.items.append(alloc, .{ .string = try vm.substring(s, m.start, m.end) });
    try appendGroups(vm, &arr.items, alloc, s, m);
    const props = (try objects.ensureProps(vm, .{ .array = arr })).?;
    try props.append(alloc, .{ .key = "index", .val = common.number(m.start) });
    try props.append(alloc, .{ .key = "input", .val = .{ .string = s } });
    try props.append(alloc, .{ .key = "groups", .val = try namedGroups(vm, code, m, arr.items.items) });
    if (code.flags.has_indices) {
        const indices = try matchIndices(vm, m);
        const indices_props = (try objects.ensureProps(vm, .{ .array = indices })).?;
        try indices_props.append(alloc, .{ .key = "groups", .val = try namedGroups(vm, code, m, indices.items.items) });
        try props.append(alloc, .{ .key = "indices", .val = .{ .array = indices } });
    }
    return .{ .array = arr };
}

/// Append what each group has matched, or undefined.
pub fn appendGroups(vm: *Vm, list: *std.ArrayListUnmanaged(Value), alloc: std.mem.Allocator, s: *JsString, m: regexp.Match) Error!void {
    try vm.chargeElements(common.copy_cost * m.captures.len);
    try list.ensureUnusedCapacity(alloc, m.captures.len - 1);
    for (m.captures[1..]) |span| {
        const text: Value = if (span.isMatched()) .{ .string = try vm.substring(s, span.start, span.end) } else .undefined;
        list.appendAssumeCapacity(text);
    }
}

fn matchIndices(vm: *Vm, m: regexp.Match) Error!*value.JsArray {
    try vm.chargeElements(common.copy_cost * m.captures.len);
    const arr = try vm.heap.newArray();
    for (m.captures) |span| {
        const pair = if (span.isMatched()) try vm.makePair(common.number(span.start), common.number(span.end)) else .undefined;
        try arr.items.append(vm.heap.alloc(), pair);
    }
    return arr;
}

/// An object with what `list` has for each group that has a name; `list` starts with
/// the whole match.
pub fn namedGroups(vm: *Vm, code: *const regexp.Compiled, m: regexp.Match, list: []const Value) Error!Value {
    if (code.names.len == 0) return .undefined;
    try vm.chargeElements(budget.property_cost * code.names.len);
    const groups = try vm.heap.newObject(null);
    for (code.names) |name| {
        // The names of a pattern are all different.
        try groups.append(vm.heap.alloc(), .{
            .key = try vm.heap.alloc().dupe(u8, name.text),
            .val = if (m.matchedGroup(code, name)) |n| list[n] else .undefined,
        });
    }
    return .{ .object = groups };
}
