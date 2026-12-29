//! The methods of `String.prototype` that need Unicode data: letter case, `normalize`
//! and `localeCompare`.

const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const locales = @import("locales.zig");
const string = @import("string.zig");
const unicode = @import("../unicode.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsString = value.JsString;
const Text = std.ArrayListUnmanaged(u8);
const Value = value.Value;
const Vm = vm_mod.Vm;
const arg = common.arg;
const native = common.native;
const text = value.string;

pub fn install(vm: *Vm) Error!void {
    const methods = [_]struct { []const u8, u8, value.NativeFnPtr }{
        .{ "localeCompare", 1, native(localeCompare) },
        .{ "normalize", 0, native(normalize) },
        .{ "toLocaleLowerCase", 0, native(toLocaleCase(.lower)) },
        .{ "toLocaleUpperCase", 0, native(toLocaleCase(.upper)) },
        .{ "toLowerCase", 0, native(toLowerCase) },
        .{ "toUpperCase", 0, native(toUpperCase) },
    };
    for (methods) |m| try install_fn.method(vm, vm.realm.string_proto, m[0], m[1], m[2]);
}

fn toLowerCase(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try changeCase(vm, try string.thisString(vm, this), .lower, .other);
}

fn toUpperCase(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return try changeCase(vm, try string.thisString(vm, this), .upper, .other);
}

fn toLocaleCase(comptime to: unicode.Case) common.Method {
    return struct {
        fn call(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const s = try string.thisString(vm, this);
            return try changeCase(vm, s, to, try locales.requested(vm, arg(args, 0)));
        }
    }.call;
}

/// `given` in other letters, for hosts that show text.
pub fn changed(vm: *Vm, given: []const u8, to: unicode.Case) Error!*JsString {
    return (try changeCase(vm, try vm.heap.newString(given), to, .other)).string;
}

fn changeCase(vm: *Vm, s: *JsString, to: unicode.Case, language: locales.Language) Error!Value {
    if (s.isAscii() and language != .turkic) {
        try vm.chargeText(s.bytes.len);
        const first = for (s.bytes, 0..) |c, i| {
            if (unicode.mapped(c, to) != c) break i;
        } else return .{ .string = s };
        const buf = try vm.backing.dupe(u8, s.bytes);
        defer vm.backing.free(buf);
        for (buf[first..]) |*c| c.* = if (to == .lower) std.ascii.toLower(c.*) else std.ascii.toUpper(c.*);
        return .{ .string = try vm.heap.newString(buf) };
    }
    try vm.chargeElements(3 * s.bytes.len);
    var out: Text = .empty;
    defer out.deinit(vm.backing);
    try out.ensureTotalCapacity(vm.backing, s.bytes.len);
    var i: usize = 0;
    var after_cased = false;
    var dotted = false;
    while (i < s.bytes.len) {
        const step = text.decode(s.bytes[i..]);
        const cp = step.cp.?;
        i += step.len;
        if (tailored(language, to, cp, dotted, s.bytes[i..])) |other| {
            try out.appendSlice(vm.backing, other);
        } else if (to == .lower and cp == 0x3A3) {
            // A sigma at the end of a word has a form of its own.
            const final = after_cased and !beforeCased(s.bytes[i..]);
            try out.appendSlice(vm.backing, if (final) "\u{3C2}" else "\u{3C3}");
        } else if (cp >= 0x80 and unicode.specialCase(cp, to) != null) {
            try out.appendSlice(vm.backing, unicode.specialCase(cp, to).?);
        } else {
            try text.appendCodePoint(vm.backing, &out, unicode.mapped(cp, to));
        }
        if (out.items.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
        if (to == .lower and !unicode.isCaseIgnorable(cp)) after_cased = unicode.isCased(cp);
        if (language != .other and endsMarks(cp)) dotted = if (to == .lower) cp == 'I' else unicode.isSoftDotted(cp);
    }
    return .{ .string = try vm.heap.newString(out.items) };
}

/// Whether a cased character comes next, apart from characters that do not count, some
/// of which are cased as well. Each of those is looked at for one sigma only, as sigma
/// itself counts.
fn beforeCased(bytes: []const u8) bool {
    var i: usize = 0;
    while (i < bytes.len) {
        const step = text.decode(bytes[i..]);
        if (!unicode.isCaseIgnorable(step.cp.?)) return unicode.isCased(step.cp.?);
        i += step.len;
    }
    return false;
}

/// What a language has instead of the mapping of `cp`, by SpecialCasing.txt of Unicode.
/// `dotted` tells whether a dot above would belong to a letter before that has its own.
fn tailored(language: locales.Language, to: unicode.Case, cp: u21, dotted: bool, rest: []const u8) ?[]const u8 {
    const dot = 0x307;
    switch (language) {
        .other => return null,
        .turkic => return if (to == .upper) (if (cp == 'i') "\u{130}" else null) else switch (cp) {
            'I' => if (markAbove(rest) == dot) "i" else "\u{131}",
            0x130 => "i",
            dot => if (dotted) "" else null,
            else => null,
        },
        .lithuanian => return if (to == .upper) (if (cp == dot and dotted) "" else null) else switch (cp) {
            'I' => if (markAbove(rest) != null) "i\u{307}" else null,
            'J' => if (markAbove(rest) != null) "j\u{307}" else null,
            0x12E => if (markAbove(rest) != null) "\u{12f}\u{307}" else null,
            0xCC => "i\u{307}\u{300}",
            0xCD => "i\u{307}\u{301}",
            0x128 => "i\u{307}\u{303}",
            else => null,
        },
    }
}

/// Whether marks after `cp` do not belong right above what is before it.
fn endsMarks(cp: u21) bool {
    const class = unicode.combiningClass(cp);
    return class == 0 or class == above;
}

const above = 230;

/// The mark right above the letter before `bytes`. Marks elsewhere are looked at for one
/// letter only, as a letter ends them.
fn markAbove(bytes: []const u8) ?u21 {
    var i: usize = 0;
    while (i < bytes.len) {
        const step = text.decode(bytes[i..]);
        if (endsMarks(step.cp.?)) return if (unicode.combiningClass(step.cp.?) == above) step.cp.? else null;
        i += step.len;
    }
    return null;
}

const Chars = std.ArrayListUnmanaged(unicode.Char);

/// The characters of `s`, decomposed and in canonical order. To be freed by the caller.
fn decomposed(vm: *Vm, s: *JsString, compatible: bool) Error!Chars {
    // For all that is done with them, too.
    try vm.chargeElements(12 * s.len);
    var chars: Chars = .empty;
    errdefer chars.deinit(vm.backing);
    var i: usize = 0;
    while (i < s.bytes.len) {
        const step = text.decode(s.bytes[i..]);
        const before = chars.items.len;
        if (before > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
        try unicode.decompose(vm.backing, &chars, step.cp.?, compatible);
        if (chars.items.len - before > 2) try vm.chargeElements(chars.items.len - before);
        i += step.len;
    }
    unicode.reorder(chars.items);
    return chars;
}

fn normalize(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const s = try string.thisString(vm, this);
    const forms = std.StaticStringMap(unicode.Form).initComptime(.{
        .{ "NFC", unicode.Form{ .compatible = false, .composed = true } },
        .{ "NFD", unicode.Form{ .compatible = false, .composed = false } },
        .{ "NFKC", unicode.Form{ .compatible = true, .composed = true } },
        .{ "NFKD", unicode.Form{ .compatible = true, .composed = false } },
    });
    const name = if (arg(args, 0) == .undefined) "NFC" else (try vm.valueToString(args[0])).bytes;
    const form = forms.get(name) orelse return vm.throwJsError("RangeError", "The normalization form should be one of NFC, NFD, NFKC, NFKD.");
    if (s.isAscii()) return .{ .string = s };
    var chars = try decomposed(vm, s, form.compatible);
    defer chars.deinit(vm.backing);
    const len = if (form.composed) unicode.compose(chars.items) else chars.items.len;
    var out: Text = .empty;
    defer out.deinit(vm.backing);
    for (chars.items[0..len]) |c| {
        try text.appendCodePoint(vm.backing, &out, c.cp);
        if (out.items.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
    }
    if (std.mem.eql(u8, out.items, s.bytes)) return .{ .string = s };
    return .{ .string = try vm.heap.newString(out.items) };
}

// An order for text that is the same everywhere: first by letters without marks and case,
// then by marks, then small letters before capitals. ASCII is in the order of the root
// collation of CLDR; other characters follow by script, in the order of Unicode.

const ascii_order = blk: {
    const order = "\t\n\x0b\x0c\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$0123456789";
    var ranks: [128]u8 = @splat(0);
    for (order, 1..) |c, i| ranks[c] = i;
    for ('a'..'z' + 1, order.len + 1..) |c, i| {
        ranks[c] = i;
        ranks[c - 32] = i;
    }
    break :blk ranks;
};

/// The weight of a character on the first level; 0 is none.
fn primary(c: unicode.Char) u32 {
    if (c.cp < 0x80) return ascii_order[c.cp];
    if (c.class != 0) return 0;
    return @as(u32, unicode.mapped(c.cp, .lower)) + 0x80;
}

fn localeCompare(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const a = try string.thisString(vm, this);
    const b = try vm.valueToString(arg(args, 0));
    _ = try locales.requested(vm, arg(args, 1));
    return .{ .number = switch (try collate(vm, a, b)) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    } };
}

fn collate(vm: *Vm, a: *JsString, b: *JsString) Error!std.math.Order {
    if (std.mem.eql(u8, a.bytes, b.bytes)) return .eq;
    if (a.isAscii() and b.isAscii()) {
        try vm.chargeText(@min(a.len, b.len));
        return collateChars(u8, a.bytes, b.bytes);
    }
    var x = try decomposed(vm, a, true);
    defer x.deinit(vm.backing);
    var y = try decomposed(vm, b, true);
    defer y.deinit(vm.backing);
    return collateChars(unicode.Char, x.items, y.items);
}

fn charOf(c: anytype) unicode.Char {
    return if (@TypeOf(c) == u8) .{ .cp = c, .class = 0 } else c;
}

fn collateChars(comptime T: type, a: []const T, b: []const T) std.math.Order {
    var marks: std.math.Order = .eq;
    var case: std.math.Order = .eq;
    var i: usize = 0;
    var j: usize = 0;
    while (true) {
        // The marks between two letters count together.
        while (true) {
            const x = if (i < a.len and primary(charOf(a[i])) == 0) charOf(a[i]).cp else 0;
            const y = if (j < b.len and primary(charOf(b[j])) == 0) charOf(b[j]).cp else 0;
            const x_done = i >= a.len or primary(charOf(a[i])) != 0;
            const y_done = j >= b.len or primary(charOf(b[j])) != 0;
            if (x_done and y_done) break;
            if (marks == .eq) marks = std.math.order(x, y);
            i += @intFromBool(!x_done);
            j += @intFromBool(!y_done);
        }
        if (i >= a.len or j >= b.len) break;
        const x = charOf(a[i]);
        const y = charOf(b[j]);
        const order = std.math.order(primary(x), primary(y));
        if (order != .eq) return order;
        // Only a capital differs from its small letter.
        if (case == .eq) case = std.math.order(@intFromBool(unicode.mapped(x.cp, .lower) != x.cp), @intFromBool(unicode.mapped(y.cp, .lower) != y.cp));
        i += 1;
        j += 1;
    }
    const rest = std.math.order(@intFromBool(i < a.len), @intFromBool(j < b.len));
    if (rest != .eq) return rest;
    return if (marks != .eq) marks else case;
}
