//! What `String.prototype` calls on a regular expression: the methods named by
//! `Symbol.match` and the like. For a plain one, whose behavior script has not
//! changed, they match directly instead of calling `exec` for every match.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const internal = @import("../value/internal.zig");
const re_mod = @import("regexp.zig");
const regexp = @import("../regexp.zig");
const replacement = @import("replacement.zig");
const typed_arrays = @import("typed_arrays.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsString = value.JsString;
const Units = value.string.Units;
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;

pub fn install(vm: *Vm) Error!void {
    const proto = vm.realm.regexp_proto;
    inline for (.{
        .{ vm.sym_match, "[Symbol.match]", 1, match },
        .{ vm.sym_match_all, "[Symbol.matchAll]", 1, matchAll },
        .{ vm.sym_replace, "[Symbol.replace]", 2, replace },
        .{ vm.sym_search, "[Symbol.search]", 1, search },
        .{ vm.sym_split, "[Symbol.split]", 2, split },
    }) |m| {
        const func = try vm.heap.newBuiltin(m[1], native(m[3]), null, m[2]);
        _ = try proto.defineSymbolProperty(vm.heap.alloc(), m[0], .hidden(.{ .native_fn = func }));
    }
    vm.realm.regexp_string_iterator_proto = try vm.heap.newObject(vm.realm.array_iterator_proto.proto);
    try install_fn.method(vm, vm.realm.regexp_string_iterator_proto, "next", 0, native(iteratorNext));
    try install_fn.toStringTag(vm, vm.realm.regexp_string_iterator_proto, "RegExp String Iterator");
}

fn begin(vm: *Vm, this: Value, args: []const Value) Error!*JsString {
    if (!this.isObjectLike()) return vm.throwJsError("TypeError", "Receiver is not an object");
    return try vm.valueToString(arg(args, 0));
}

fn isUnicode(flags: *const JsString) bool {
    return re_mod.hasFlag(flags, 'u') or re_mod.hasFlag(flags, 'v');
}

/// All matches of a plain regular expression with the flag `g`. No script may run
/// before the last one.
const Matches = struct {
    vm: *Vm,
    re: *value.JsRegExp,
    s: *JsString,
    units: Units,
    from: usize = 0,

    fn start(vm: *Vm, re: *value.JsRegExp, s: *JsString) Error!Matches {
        try re_mod.setLastIndex(vm, .{ .regexp = re }, 0);
        return .{ .vm = vm, .re = re, .s = s, .units = try vm.unitsOf(s) };
    }

    /// The caller frees the match with `vm.backing`.
    fn next(self: *Matches) Error!?regexp.Match {
        if (self.from > self.units.len()) return null;
        const flags = self.re.compiled.flags;
        const m = try re_mod.findFrom(self.vm, self.re, self.s, self.units, self.from, flags.sticky) orelse return null;
        self.from = if (m.end > m.start) m.end else re_mod.advance(self.units, m.end, flags.readsPairs());
        return m;
    }
};

/// After a match of nothing, go on at the next character.
fn skipEmpty(vm: *Vm, re: Value, s: *JsString, matched: *const JsString, unicode: bool) Error!void {
    if (matched.len > 0) return;
    const index = try re_mod.toLength(vm, try re_mod.lastIndexValue(vm, re));
    try re_mod.setLastIndex(vm, re, re_mod.advance(try vm.unitsOf(s), index, unicode));
}

fn match(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try begin(vm, this, args);
    const flags = try re_mod.flagsOf(vm, this);
    if (!re_mod.hasFlag(flags, 'g')) return try re_mod.execObject(vm, this, s);
    const out = try vm.heap.newArray();
    const alloc = vm.heap.alloc();
    if (re_mod.isPlain(vm, this)) {
        var matches = try Matches.start(vm, this.regexp, s);
        while (try matches.next()) |m| {
            defer m.deinit(vm.backing);
            try vm.chargeElements(common.copy_cost);
            try out.items.append(alloc, .{ .string = try vm.substring(s, m.start, m.end) });
        }
    } else {
        try re_mod.setLastIndex(vm, this, 0);
        while (true) {
            const result = try re_mod.execObject(vm, this, s);
            if (result == .null_val) break;
            const matched = try vm.valueToString(try vm.getNamed(result, "0"));
            try out.items.append(alloc, .{ .string = matched });
            try skipEmpty(vm, this, s, matched, isUnicode(flags));
        }
    }
    return if (out.items.items.len == 0) .null_val else .{ .array = out };
}

fn search(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try begin(vm, this, args);
    const before = try re_mod.lastIndexValue(vm, this);
    if (!isSame(before, .{ .number = 0 })) try re_mod.setLastIndex(vm, this, 0);
    const result = try re_mod.execObject(vm, this, s);
    if (!isSame(try re_mod.lastIndexValue(vm, this), before)) try re_mod.setLastIndexValue(vm, this, before);
    return if (result == .null_val) .{ .number = -1 } else try vm.getNamed(result, "index");
}

/// ECMA-262 `SameValue`.
fn isSame(a: Value, b: Value) bool {
    if (a == .number and b == .number and a.number == 0 and b.number == 0) {
        return std.math.signbit(a.number) == std.math.signbit(b.number);
    }
    return Value.sameValueZero(a, b);
}

// Replacing

/// A match that is to be replaced.
const Found = struct {
    matched: *JsString,
    position: usize,
    groups: replacement.Values,
};

fn replace(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try begin(vm, this, args);
    var by = arg(args, 1);
    if (!by.isCallable()) {
        const string = try vm.valueToString(by);
        by = .{ .string = string };
    }
    var arena_state = std.heap.ArenaAllocator.init(vm.backing);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: replacement.Builder = .{ .vm = vm };
    defer out.deinit();

    const flags = try re_mod.flagsOf(vm, this);
    const global = re_mod.hasFlag(flags, 'g');
    const plain = re_mod.isPlain(vm, this);
    if (plain and by == .string) return try replaceWithText(vm, this.regexp, s, by.string, &out);

    var list: std.ArrayListUnmanaged(Found) = .empty;
    if (plain and global) {
        var matches = try Matches.start(vm, this.regexp, s);
        while (try matches.next()) |m| {
            defer m.deinit(vm.backing);
            var groups: std.ArrayListUnmanaged(Value) = .empty;
            const matched = try vm.substring(s, m.start, m.end);
            try groups.append(arena, .{ .string = matched });
            try re_mod.appendGroups(vm, &groups, arena, s, m);
            const named = try re_mod.namedGroups(vm, this.regexp.compiled, m, groups.items);
            try list.append(arena, .{ .matched = matched, .position = m.start, .groups = .{ .captures = groups.items[1..], .named = named } });
        }
    } else {
        if (global) try re_mod.setLastIndex(vm, this, 0);
        var results: std.ArrayListUnmanaged(Value) = .empty;
        while (true) {
            const result = try re_mod.execObject(vm, this, s);
            if (result == .null_val) break;
            try vm.chargeElements(common.copy_cost);
            try results.append(arena, result);
            if (!global) break;
            const matched = try vm.valueToString(try vm.getNamed(result, "0"));
            try skipEmpty(vm, this, s, matched, isUnicode(flags));
        }
        for (results.items, 1..) |result, next| {
            const found = try readResult(vm, arena, result, s);
            try replaceOne(vm, &out, s, by, found, results.items[next..]);
        }
    }
    for (list.items, 1..) |found, next| try replaceOne(vm, &out, s, by, found, list.items[next..]);
    return try finishReplace(&out, s);
}

fn finishReplace(out: *replacement.Builder, s: *JsString) Error!Value {
    if (out.done == 0 and out.bytes.items.len == 0) return .{ .string = s };
    if (out.done < s.len) try out.append((try out.vm.unitsOf(s)).slice(out.done, s.len));
    return try out.finish();
}

fn replaceWithText(vm: *Vm, re: *value.JsRegExp, s: *JsString, template: *JsString, out: *replacement.Builder) Error!Value {
    const text = try vm.unitsOf(s);
    const by = try vm.unitsOf(template);
    if (!re.compiled.flags.global) {
        const m = try re_mod.execMatch(vm, re, s) orelse return .{ .string = s };
        defer m.deinit(vm.backing);
        try expandMatch(out, by, text, re.compiled, m);
    } else {
        var matches = try Matches.start(vm, re, s);
        while (try matches.next()) |m| {
            defer m.deinit(vm.backing);
            try expandMatch(out, by, text, re.compiled, m);
        }
    }
    return try finishReplace(out, s);
}

fn expandMatch(out: *replacement.Builder, by: Units, text: Units, code: *const regexp.Compiled, m: regexp.Match) Error!void {
    try out.append(text.slice(out.done, m.start));
    try replacement.expand(out, by, text, m.start, text.slice(m.start, m.end), replacement.Spans{ .text = text, .code = code, .match = m });
    out.done = m.end;
}

/// Read a result that `exec` returned, which can be any object.
fn readResult(vm: *Vm, arena: std.mem.Allocator, result: Value, s: *JsString) Error!Found {
    const len = try re_mod.toLength(vm, try vm.getNamed(result, "length"));
    const matched = try vm.valueToString(try vm.getNamed(result, "0"));
    const position = try vm.toIntegerOrInfinity(try vm.getNamed(result, "index"));
    var captures: std.ArrayListUnmanaged(Value) = .empty;
    for (1..@max(len, 1)) |i| {
        try vm.chargeBigInt(1);
        const capture = try vm.getProperty(result, common.number(i));
        try captures.append(arena, if (capture == .undefined) capture else .{ .string = try vm.valueToString(capture) });
    }
    return .{
        .matched = matched,
        .position = @intFromFloat(std.math.clamp(position, 0, @as(f64, @floatFromInt(s.len)))),
        .groups = .{ .captures = captures.items, .named = try vm.getNamed(result, "groups") },
    };
}

/// `rest` is what the caller still has to replace.
fn replaceOne(vm: *Vm, out: *replacement.Builder, s: *JsString, by: Value, found: Found, rest: anytype) Error!void {
    const text = try vm.unitsOf(s);
    var single: replacement.Builder = .{ .vm = vm };
    defer single.deinit();
    if (by == .string) {
        var groups = found.groups;
        if (groups.named != .undefined) groups.named = try vm.toObject(groups.named);
        try replacement.expand(&single, try vm.unitsOf(by.string), text, found.position, try vm.unitsOf(found.matched), groups);
    } else {
        var call_args: std.ArrayListUnmanaged(Value) = .empty;
        defer call_args.deinit(vm.backing);
        try call_args.append(vm.backing, .{ .string = found.matched });
        try call_args.appendSlice(vm.backing, found.groups.captures);
        try call_args.appendSlice(vm.backing, &.{ common.number(found.position), .{ .string = s } });
        if (found.groups.named != .undefined) try call_args.append(vm.backing, found.groups.named);
        try single.appendString(try vm.valueToString(try vm.callHolding(.{ s, found, rest }, by, .undefined, call_args.items)));
    }
    // A made-up result can go back; its replacement is then left out.
    if (found.position < out.done) return;
    try out.append(text.slice(out.done, found.position));
    try out.appendBytes(single.bytes.items);
    out.done = found.position +| found.matched.len;
}

// Splitting

fn split(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try begin(vm, this, args);
    if (re_mod.isPlain(vm, this)) {
        // Converting the limit can run script that changes the pattern.
        const re = this.regexp.*;
        return try splitPlain(vm, &re, s, try splitLimit(vm, arg(args, 1)));
    }
    const ctor = try typed_arrays.speciesConstructor(vm, this, vm.realm.regexp_ctor);
    const flags = try re_mod.flagsOf(vm, this);
    var new_flags = flags;
    if (!re_mod.hasFlag(flags, 'y')) new_flags = try value.string.concat(&vm.heap, flags, try vm.heap.newString("y"));
    const splitter = try vm.constructValue(ctor, &.{ this, .{ .string = new_flags } });
    return try splitWith(vm, splitter, s, try splitLimit(vm, arg(args, 1)), isUnicode(flags));
}

/// ECMA-262 `ToUint32`.
fn splitLimit(vm: *Vm, val: Value) Error!usize {
    if (val == .undefined) return std.math.maxInt(u32);
    return @as(u32, @bitCast((Value{ .number = try vm.toNumber(val) }).toInt32()));
}

fn splitPlain(vm: *Vm, re: *const value.JsRegExp, s: *JsString, limit: usize) Error!Value {
    const out = try vm.heap.newArray();
    if (limit == 0) return .{ .array = out };
    const alloc = vm.heap.alloc();
    const units = try vm.unitsOf(s);
    var done: usize = 0;
    var from: usize = 0;
    while (from < s.len or s.len == 0) {
        // Every place is tried in turn, so the flag `y` changes nothing.
        const m = try re_mod.findUnnoted(vm, re, units, from, false) orelse break;
        defer m.deinit(vm.backing);
        if (m.start >= s.len and s.len > 0) break;
        vm.realm.last_match.note(s, m);
        if (s.len == 0) return .{ .array = out };
        if (m.end == done) {
            from = re_mod.advance(units, m.start, re.compiled.flags.readsPairs());
            continue;
        }
        try out.items.append(alloc, .{ .string = try vm.substring(s, done, m.start) });
        if (out.items.items.len == limit) return .{ .array = out };
        try re_mod.appendGroups(vm, &out.items, alloc, s, m);
        if (out.items.items.len >= limit) {
            out.items.items.len = limit;
            return .{ .array = out };
        }
        done = m.end;
        // A match of nothing after `done` moves on by itself.
        from = done;
    }
    try out.items.append(alloc, .{ .string = try vm.substring(s, done, s.len) });
    return .{ .array = out };
}

fn splitWith(vm: *Vm, splitter: Value, s: *JsString, limit: usize, unicode: bool) Error!Value {
    const out = try vm.heap.newArray();
    if (limit == 0) return .{ .array = out };
    const alloc = vm.heap.alloc();
    if (s.len == 0) {
        if (try re_mod.execObject(vm, splitter, s) == .null_val) try out.items.append(alloc, .{ .string = s });
        return .{ .array = out };
    }
    const units = try vm.unitsOf(s);
    var done: usize = 0;
    var at: usize = 0;
    while (at < s.len) {
        try re_mod.setLastIndex(vm, splitter, at);
        const result = try re_mod.execObject(vm, splitter, s);
        const end = if (result == .null_val) done else @min(try re_mod.toLength(vm, try re_mod.lastIndexValue(vm, splitter)), s.len);
        if (end == done) {
            at = re_mod.advance(units, at, unicode);
            continue;
        }
        try out.items.append(alloc, .{ .string = try vm.substring(s, done, @max(at, done)) });
        if (out.items.items.len == limit) return .{ .array = out };
        done = end;
        const len = try re_mod.toLength(vm, try vm.getNamed(result, "length"));
        for (1..@max(len, 1)) |i| {
            try vm.chargeBigInt(1);
            try out.items.append(alloc, try vm.getProperty(result, common.number(i)));
            if (out.items.items.len == limit) return .{ .array = out };
        }
        at = done;
    }
    try out.items.append(alloc, .{ .string = try vm.substring(s, done, s.len) });
    return .{ .array = out };
}

// Iterating

const Iterator = internal.Slot(IteratorState, "RegExp String Iterator");

const IteratorState = struct {
    re: Value,
    text: *JsString,
    global: bool,
    unicode: bool,
    done: bool = false,

    pub fn trace(self: *IteratorState, visitor: *internal.Visitor) void {
        visitor.visit(self.re);
        visitor.visit(.{ .string = self.text });
    }
};

fn matchAll(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try begin(vm, this, args);
    const ctor = try typed_arrays.speciesConstructor(vm, this, vm.realm.regexp_ctor);
    const flags = try re_mod.flagsOf(vm, this);
    const re = try vm.constructValue(ctor, &.{ this, .{ .string = flags } });
    try re_mod.setLastIndex(vm, re, try re_mod.toLength(vm, try re_mod.lastIndexValue(vm, this)));
    return try Iterator.create(vm, vm.realm.regexp_string_iterator_proto, .{
        .re = re,
        .text = s,
        .global = re_mod.hasFlag(flags, 'g'),
        .unicode = isUnicode(flags),
    });
}

fn iteratorNext(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const state = try Iterator.need(vm, this);
    if (state.done) return try vm.makeIterResult(.undefined, true);
    // It is over when something throws.
    state.done = true;
    const result = try re_mod.execObject(vm, state.re, state.text);
    if (result == .null_val) return try vm.makeIterResult(.undefined, true);
    if (state.global) {
        const matched = try vm.valueToString(try vm.getNamed(result, "0"));
        try skipEmpty(vm, state.re, state.text, matched, state.unicode);
        state.done = false;
    }
    return try vm.makeIterResult(result, false);
}
