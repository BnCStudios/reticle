const std = @import("std");
const arrays = @import("arrays.zig");
const bigint = @import("../bigint.zig");
const budget = @import("../vm/budget.zig");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const number_mod = @import("number.zig");
const string_patterns = @import("string_patterns.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsString = value.JsString;
const Text = std.ArrayListUnmanaged(u8);
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const copy_cost = common.copy_cost;
const native = common.native;
const text = value.string;

pub fn install(vm: *Vm) Error!void {
    const proto = vm.string_proto;
    const methods = [_]struct { []const u8, u8, value.NativeFnPtr }{
        .{ "at", 1, native(at) },
        .{ "charAt", 1, native(charAt) },
        .{ "charCodeAt", 1, native(charCodeAt) },
        .{ "codePointAt", 1, native(codePointAt) },
        .{ "concat", 1, native(concat) },
        .{ "endsWith", 1, native(endsWith) },
        .{ "includes", 1, native(includes) },
        .{ "indexOf", 1, native(indexOf) },
        .{ "isWellFormed", 0, native(isWellFormed) },
        .{ "lastIndexOf", 1, native(lastIndexOf) },
        .{ "match", 1, string_patterns.stringMatch },
        .{ "matchAll", 1, string_patterns.stringMatchAll },
        .{ "padEnd", 1, native(padEnd) },
        .{ "padStart", 1, native(padStart) },
        .{ "repeat", 1, native(repeat) },
        .{ "replace", 2, string_patterns.stringReplace },
        .{ "replaceAll", 2, string_patterns.stringReplaceAll },
        .{ "search", 1, string_patterns.stringSearch },
        .{ "slice", 2, native(slice) },
        .{ "split", 2, native(split) },
        .{ "startsWith", 1, native(startsWith) },
        .{ "substr", 2, native(substr) },
        .{ "substring", 2, native(substring) },
        .{ "toLowerCase", 0, native(toLowerCase) },
        .{ "toString", 0, native(valueOf) },
        .{ "toUpperCase", 0, native(toUpperCase) },
        .{ "toWellFormed", 0, native(toWellFormed) },
        .{ "trim", 0, native(trim) },
        .{ "trimEnd", 0, native(trimEnd) },
        .{ "trimStart", 0, native(trimStart) },
        .{ "valueOf", 0, native(valueOf) },
    };
    for (methods) |m| try install_fn.method(vm, proto, m[0], m[1], m[2]);
    try proto.defineHidden(vm.heap.alloc(), "trimLeft", proto.getOwn("trimStart").?);
    try proto.defineHidden(vm.heap.alloc(), "trimRight", proto.getOwn("trimEnd").?);
    (try proto.ensureRare(vm.heap.alloc())).primitive = .{ .string = try vm.heap.newString("") };

    const statics = (try install_fn.constructor(vm, "String", 1, construct, proto)).props.?;
    try install_fn.method(vm, statics, "fromCharCode", 1, native(fromCharCode));
    try install_fn.method(vm, statics, "fromCodePoint", 1, native(fromCodePoint));
    try install_fn.method(vm, statics, "raw", 1, native(raw));
}

fn construct(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = common.vmFromOpaque(vm_ptr);
    if (args.len == 0) return try number_mod.wrapIfNew(vm, try newString(vm, ""));
    if (args[0] == .symbol and !vm.in_construct_call) {
        const formatted = try args[0].symbol.formatAlloc(vm.backing);
        defer vm.backing.free(formatted);
        return try newString(vm, formatted);
    }
    const in_new = vm.in_construct_call;
    const prim = Value{ .string = try vm.valueToString(args[0]) };
    return if (in_new) try vm.toObject(prim) else prim;
}

/// `String.prototype.toString` and `valueOf`.
fn valueOf(vm: *Vm, this: Value, _: []const Value) Error!Value {
    if (this == .string) return this;
    if (this == .object) if (this.object.primitive()) |p| if (p == .string) return p;
    return vm.throwJsError("TypeError", "Receiver is not a String");
}

fn newString(vm: *Vm, bytes: []const u8) Error!Value {
    return .{ .string = try vm.heap.newString(bytes) };
}

/// The string that a method works on.
pub fn thisString(vm: *Vm, this: Value) Error!*JsString {
    if (this.isNullish()) return vm.throwJsError("TypeError", "String method called on null or undefined");
    return try vm.valueToString(this);
}

pub fn requireString(vm: *Vm, this: Value) Error![]const u8 {
    return (try thisString(vm, this)).bytes;
}

/// Append to a string being built, which cannot outgrow the largest one there can be.
pub fn appendText(vm: *Vm, buf: *Text, bytes: []const u8) Error!void {
    if (buf.items.len + bytes.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
    try vm.chargeBytes(bytes.len);
    try buf.appendSlice(vm.backing, bytes);
}

/// `appendText` for a part of a string that can begin or end inside a character.
pub fn appendUnits(vm: *Vm, buf: *Text, units: text.Units) Error!void {
    switch (units) {
        .ascii => |bytes| try appendText(vm, buf, bytes),
        .wide => |wide| {
            try vm.chargeBytes(wide.len *| 3);
            var i: usize = 0;
            while (i < wide.len) {
                const cp = units.codePointAt(i);
                if (buf.items.len + 4 > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
                try text.appendCodePoint(vm.backing, buf, cp);
                i += if (cp > 0xFFFF) 2 else 1;
            }
        },
    }
}

/// An integer argument, within 0...len.
fn position(vm: *Vm, val: Value, len: usize) Error!usize {
    const n = try vm.toIntegerOrInfinity(val);
    return @intFromFloat(std.math.clamp(n, 0, @as(f64, @floatFromInt(len))));
}

/// An integer argument that is the index of a unit, or null.
fn unitIndex(vm: *Vm, val: Value, len: usize) Error!?usize {
    const n = try vm.toIntegerOrInfinity(val);
    return if (n < 0 or n >= @as(f64, @floatFromInt(len))) null else @intFromFloat(n);
}

// Building strings

fn fromCharCode(vm: *Vm, _: Value, args: []const Value) Error!Value {
    var buf: Text = .empty;
    defer buf.deinit(vm.backing);
    for (args) |a| {
        const unit: u16 = @truncate(@as(u32, @bitCast((Value{ .number = try vm.toNumber(a) }).toInt32())));
        try text.appendCodePoint(vm.backing, &buf, unit);
    }
    return try newString(vm, buf.items);
}

fn fromCodePoint(vm: *Vm, _: Value, args: []const Value) Error!Value {
    var buf: Text = .empty;
    defer buf.deinit(vm.backing);
    for (args) |a| {
        const n = try vm.toNumber(a);
        if (!(n >= 0 and n <= 0x10FFFF) or @trunc(n) != n) return vm.throwJsError("RangeError", "Invalid code point");
        try text.appendCodePoint(vm.backing, &buf, @intFromFloat(n));
    }
    return try newString(vm, buf.items);
}

fn raw(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const template = try vm.toObject(arg(args, 0));
    const literals = try vm.toObject(try vm.getNamed(template, "raw"));
    const len = try arrays.lengthOf(vm, literals);
    var buf: Text = .empty;
    defer buf.deinit(vm.backing);
    for (0..len) |i| {
        try vm.chargeElements(budget.text_cost);
        const literal = try vm.getProperty(literals, common.number(i));
        try appendText(vm, &buf, (try vm.valueToString(literal)).bytes);
        if (i + 1 < len and i + 1 < args.len) try appendText(vm, &buf, (try vm.valueToString(args[i + 1])).bytes);
    }
    return try newString(vm, buf.items);
}

fn concat(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    if (args.len == 0) return .{ .string = s };
    var buf: Text = .empty;
    defer buf.deinit(vm.backing);
    try appendText(vm, &buf, s.bytes);
    for (args) |a| try appendText(vm, &buf, (try vm.valueToString(a)).bytes);
    return try newString(vm, buf.items);
}

fn repeat(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const n = try vm.toIntegerOrInfinity(arg(args, 0));
    if (n < 0 or std.math.isInf(n)) return vm.throwJsError("RangeError", "Invalid count value for String.prototype.repeat");
    if (n == 0 or s.len == 0) return try newString(vm, "");
    return try repeated(vm, s.bytes, value.saturatingInt(usize, n), "", "");
}

/// A string of `before`, `count` times `bytes`, and `after`.
fn repeated(vm: *Vm, bytes: []const u8, count: usize, before: []const u8, after: []const u8) Error!Value {
    const middle = std.math.mul(usize, bytes.len, count) catch return error.StringLimitExceeded;
    const total = before.len +| middle +| after.len;
    if (vm.heap.string_bytes +| total > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
    try vm.chargeBytes(total);
    try vm.chargeElements(count);
    const buf = try vm.backing.alloc(u8, total);
    defer vm.backing.free(buf);
    @memcpy(buf[0..before.len], before);
    for (0..count) |i| @memcpy(buf[before.len + i * bytes.len ..][0..bytes.len], bytes);
    @memcpy(buf[before.len + middle ..], after);
    return try newString(vm, buf);
}

fn padStart(vm: *Vm, this: Value, args: []const Value) Error!Value {
    return try pad(vm, this, args, .start);
}

fn padEnd(vm: *Vm, this: Value, args: []const Value) Error!Value {
    return try pad(vm, this, args, .end);
}

fn pad(vm: *Vm, this: Value, args: []const Value, side: enum { start, end }) Error!Value {
    const s = try thisString(vm, this);
    const wanted = try vm.toIntegerOrInfinity(arg(args, 0));
    if (wanted <= @as(f64, @floatFromInt(s.len))) return .{ .string = s };
    const filler = if (arg(args, 1) == .undefined) try vm.heap.newString(" ") else try vm.valueToString(args[1]);
    if (filler.len == 0) return .{ .string = s };
    if (wanted > @as(f64, @floatFromInt(vm.heap.limits.max_string_bytes))) return error.StringLimitExceeded;

    const missing = @as(usize, @intFromFloat(wanted)) - s.len;
    const part = (try vm.substring(filler, 0, missing % filler.len)).bytes;
    if (side == .end) {
        return try repeated(vm, filler.bytes, missing / filler.len, s.bytes, part);
    }
    const end = try std.mem.concat(vm.backing, u8, &.{ part, s.bytes });
    defer vm.backing.free(end);
    return try repeated(vm, filler.bytes, missing / filler.len, "", end);
}

// Reading units

fn charAt(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const i = try unitIndex(vm, arg(args, 0), s.len) orelse return try newString(vm, "");
    return try vm.unitString(s, i);
}

fn at(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const i = try common.elementIndex(vm, arg(args, 0), s.len) orelse return .undefined;
    return try vm.unitString(s, i);
}

fn charCodeAt(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const i = try unitIndex(vm, arg(args, 0), s.len) orelse return .{ .number = std.math.nan(f64) };
    return common.number((try vm.unitsOf(s)).at(i));
}

fn codePointAt(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const i = try unitIndex(vm, arg(args, 0), s.len) orelse return .undefined;
    return common.number((try vm.unitsOf(s)).codePointAt(i));
}

fn isWellFormed(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const s = try thisString(vm, this);
    if (s.isAscii()) return .{ .bool_val = true };
    try vm.chargeScan(s.bytes.len);
    return .{ .bool_val = text.nextHalf(s.bytes, 0) == null };
}

fn toWellFormed(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return .{ .string = try vm.wellFormed(try thisString(vm, this)) };
}

// Parts

fn slice(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const start = try common.relative(vm, arg(args, 0), s.len, 0);
    const end = try common.relative(vm, arg(args, 1), s.len, s.len);
    return .{ .string = try vm.substring(s, start, @max(start, end)) };
}

fn substring(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const start = try position(vm, arg(args, 0), s.len);
    const end = if (arg(args, 1) == .undefined) s.len else try position(vm, args[1], s.len);
    return .{ .string = try vm.substring(s, @min(start, end), @max(start, end)) };
}

fn substr(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const start = try common.relative(vm, arg(args, 0), s.len, 0);
    const len = if (arg(args, 1) == .undefined) s.len - start else try position(vm, args[1], s.len - start);
    return .{ .string = try vm.substring(s, start, start + len) };
}

fn trim(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try trimmed(vm, this, true, true);
}

fn trimStart(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try trimmed(vm, this, true, false);
}

fn trimEnd(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try trimmed(vm, this, false, true);
}

fn trimmed(vm: *Vm, this: Value, at_start: bool, at_end: bool) Error!Value {
    const s = try thisString(vm, this);
    var part = s.bytes;
    if (at_start) while (true) {
        const n = bigint.whitespaceLen(part);
        if (n == 0) break;
        part = part[n..];
    };
    if (at_end) while (part.len > 0) {
        var start = part.len - 1;
        while (start > 0 and part[start] & 0xC0 == 0x80) start -= 1;
        if (bigint.whitespaceLen(part[start..]) == 0) break;
        part = part[0..start];
    };
    if (part.len == s.bytes.len) return .{ .string = s };
    try vm.chargeText(s.bytes.len - part.len);
    return try newString(vm, part);
}

fn split(vm: *Vm, this: Value, args: []const Value) Error!Value {
    if (this.isNullish()) return vm.throwJsError("TypeError", "String method called on null or undefined");
    const separator = arg(args, 0);
    if (separator.isObjectLike()) {
        const splitter = try vm.getProperty(separator, .{ .symbol = vm.sym_split });
        if (!splitter.isNullish()) {
            if (!splitter.isCallable()) return vm.throwJsError("TypeError", "Symbol.split is not a function");
            return try vm.callValue(splitter, separator, &.{ this, arg(args, 1) });
        }
    }
    const s = try thisString(vm, this);
    const limit: usize = if (arg(args, 1) == .undefined)
        std.math.maxInt(u32)
    else
        @as(u32, @bitCast((Value{ .number = try vm.toNumber(args[1]) }).toInt32()));
    if (separator == .regexp) return try splitByRegExp(vm, s.bytes, separator.regexp, limit);
    const between = try vm.valueToString(separator);
    const out = try vm.heap.newArray();
    if (limit == 0) return .{ .array = out };
    const alloc = vm.heap.alloc();
    if (separator == .undefined or (s.len == 0 and between.len > 0)) {
        try out.items.append(alloc, .{ .string = s });
        return .{ .array = out };
    }
    if (between.len == 0) {
        const count = @min(s.len, limit);
        try vm.chargeElements(copy_cost *| count);
        try out.items.ensureTotalCapacityPrecise(alloc, count);
        for (0..count) |i| out.items.appendAssumeCapacity(try vm.unitString(s, i));
        return .{ .array = out };
    }
    var start: usize = 0;
    while (out.items.items.len < limit) {
        const end = try vm.indexOfText(s, start, between);
        try vm.chargeElements(copy_cost);
        try out.items.append(alloc, .{ .string = try vm.substring(s, start, end orelse s.len) });
        start = (end orelse break) + between.len;
    }
    return .{ .array = out };
}

/// Works on bytes until `RegExp.prototype` has its own `Symbol.split`.
fn splitByRegExp(vm: *Vm, s: []const u8, re: *value.JsRegExp, limit: usize) Error!Value {
    const out = try vm.heap.newArray();
    const alloc = vm.heap.alloc();
    var from: usize = 0;
    var last: usize = 0;
    while (from <= s.len and out.items.items.len < limit) {
        const m = try vm.execRegExp(re, s, from) orelse break;
        if (m.start == m.end and m.end == last) {
            if (from >= s.len) break;
            from += 1;
            continue;
        }
        try out.items.append(alloc, try newString(vm, s[last..m.start]));
        for (m.captures[1..@max(m.capture_count, 1)]) |sp| {
            if (out.items.items.len >= limit) break;
            try out.items.append(alloc, if (sp.isMatched()) try newString(vm, s[sp.start..sp.end]) else .undefined);
        }
        last = m.end;
        if (m.start == m.end and m.end >= s.len) break;
        from = m.end + @intFromBool(m.start == m.end);
    }
    if (out.items.items.len < limit) try out.items.append(alloc, try newString(vm, s[last..]));
    return .{ .array = out };
}

// Searches

fn isRegExp(vm: *Vm, val: Value) Error!bool {
    if (!val.isObjectLike()) return false;
    const matcher = try vm.getProperty(val, .{ .symbol = vm.sym_match });
    return if (matcher != .undefined) matcher.isTruthy() else val == .regexp;
}

/// The text to search for, which cannot be a regular expression.
fn needleArg(vm: *Vm, args: []const Value) Error!*JsString {
    if (try isRegExp(vm, arg(args, 0))) return vm.throwJsError("TypeError", "First argument must not be a regular expression");
    return try vm.valueToString(arg(args, 0));
}

fn matchesAt(vm: *Vm, s: *JsString, i: usize, needle: *JsString) Error!Value {
    if (needle.len > s.len or i > s.len - needle.len) return .{ .bool_val = false };
    try vm.chargeScan(needle.len);
    return .{ .bool_val = (try vm.unitsOf(s)).matchesAt(i, try vm.unitsOf(needle)) };
}

fn startsWith(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const needle = try needleArg(vm, args);
    return try matchesAt(vm, s, try position(vm, arg(args, 1), s.len), needle);
}

fn endsWith(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const needle = try needleArg(vm, args);
    const end = if (arg(args, 1) == .undefined) s.len else try position(vm, args[1], s.len);
    if (needle.len > end) return .{ .bool_val = false };
    return try matchesAt(vm, s, end - needle.len, needle);
}

fn includes(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const needle = try needleArg(vm, args);
    return .{ .bool_val = try vm.indexOfText(s, try position(vm, arg(args, 1), s.len), needle) != null };
}

fn found(index: ?usize) Value {
    return if (index) |i| common.number(i) else .{ .number = -1 };
}

fn indexOf(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const needle = try vm.valueToString(arg(args, 0));
    return found(try vm.indexOfText(s, try position(vm, arg(args, 1), s.len), needle));
}

fn lastIndexOf(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try thisString(vm, this);
    const needle = try vm.valueToString(arg(args, 0));
    const n = try vm.toNumber(arg(args, 1));
    const start = if (std.math.isNan(n)) s.len else try position(vm, .{ .number = n }, s.len);
    if (needle.len > s.len) return found(null);
    var steps: usize = 0;
    const index = text.lastIndexOf(try vm.unitsOf(s), start, try vm.unitsOf(needle), &steps);
    try vm.chargeScan(steps);
    return found(index);
}

// Letter case

fn toLowerCase(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try mapped(vm, this, std.ascii.toLower);
}

fn toUpperCase(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try mapped(vm, this, std.ascii.toUpper);
}

fn mapped(vm: *Vm, this: Value, map: *const fn (u8) u8) Error!Value {
    const s = try thisString(vm, this);
    try vm.chargeScan(s.bytes.len);
    const buf = try vm.backing.alloc(u8, s.bytes.len);
    defer vm.backing.free(buf);
    for (s.bytes, buf) |c, *out| out.* = map(c);
    return try newString(vm, buf);
}
