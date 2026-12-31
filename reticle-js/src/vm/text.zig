//! Work on strings that is charged for its size.

const std = @import("std");
const budget = @import("budget.zig");
const bytecode = @import("../bytecode.zig");
const numbers = @import("../numbers.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const JsString = value.JsString;
const string = value.string;
const Units = string.Units;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// The units of `s`, which stay valid as long as it does.
pub fn unitsOf(self: *Vm, s: *JsString) Error!Units {
    if (!s.isAscii() and s.wide == null) try self.chargeScan(s.bytes.len);
    return try s.units(&self.heap);
}

/// The unit at `i`, as a string of its own.
pub fn unitString(self: *Vm, s: *JsString, i: usize) Error!Value {
    return .{ .string = try string.fromUnit(&self.heap, (try unitsOf(self, s)).at(i)) };
}

/// The units from `start` to `end` of `s`.
pub fn substring(self: *Vm, s: *JsString, start: usize, end: usize) Error!*JsString {
    if (start == 0 and end == s.len) return s;
    const part = (try unitsOf(self, s)).slice(start, end);
    try self.chargeScan(part.len());
    return try string.fromUnits(&self.heap, part);
}

/// `a` and `b` after each other, charged for what is copied of long strings.
pub fn concat(self: *Vm, a: *JsString, b: *JsString) Error!*JsString {
    const s = try string.concat(&self.heap, a, b);
    if (s != a and s != b and s.bytes.len >= string.long) try self.chargeBytes(if (s.bytes.ptr == a.bytes.ptr) b.bytes.len else s.bytes.len);
    return s;
}

/// The text of `pieces`, which `to_piece` has made, after each other. All of it is copied once.
pub fn joinPieces(self: *Vm, pieces: []const Value) Error!*JsString {
    self.noteParts(budget.piece_parts * pieces.len);
    // Found out before anything is converted, which is charged for.
    if (canCompletePair(pieces)) return try joinOneByOne(self, pieces);
    var numerals: [bytecode.max_pieces][numbers.max_len]u8 = undefined;
    var texts: [bytecode.max_pieces][]const u8 = undefined;
    var count: usize = 0;
    var len: usize = 0;
    var units: usize = 0;
    var last: ?*JsString = null;
    for (pieces, numerals[0..pieces.len]) |piece, *numeral| {
        const made: ?*JsString = switch (piece) {
            .string => |s| s,
            .number, .bool_val, .undefined, .null_val => null,
            else => try self.valueToString(piece),
        };
        const text = if (made) |s| s.bytes else switch (piece) {
            .number => |n| numbers.format(numeral, n),
            .bool_val => |b| if (b) "true" else "false",
            .undefined => "undefined",
            else => "null",
        };
        if (text.len == 0) continue;
        texts[count] = text;
        count += 1;
        len = std.math.add(usize, len, text.len) catch return error.StringLimitExceeded;
        units = std.math.add(usize, units, if (made) |s| s.len else text.len) catch return error.StringLimitExceeded;
        last = made;
    }
    if (count == 0) return try self.heap.newString("");
    if (count == 1) return last orelse try self.heap.newString(texts[0]);
    const s = try string.join(&self.heap, texts[0..count], len, units);
    if (len >= string.long) try self.chargeBytes(if (s.bytes.ptr == texts[0].ptr) len - texts[0].len else len);
    return s;
}

/// Whether a piece may begin with half of a pair, which the end of the one before can complete.
fn canCompletePair(pieces: []const Value) bool {
    for (pieces[1..]) |piece| {
        if (piece == .string and piece.string.bytes.len > 0 and piece.string.bytes[0] == 0xED) return true;
    }
    return false;
}

fn joinOneByOne(self: *Vm, pieces: []const Value) Error!*JsString {
    var s = try self.valueToString(pieces[0]);
    for (pieces[1..]) |piece| s = try concat(self, s, try self.valueToString(piece));
    return s;
}

/// `s` with U+FFFD for every half of a pair.
pub fn wellFormed(self: *Vm, s: *JsString) Error!*JsString {
    if (s.isAscii()) return s;
    try self.chargeScan(s.bytes.len);
    if (string.nextHalf(s.bytes, 0) == null) return s;
    const bytes = try self.backing.dupe(u8, s.bytes);
    defer self.backing.free(bytes);
    string.replaceHalves(bytes);
    return try self.heap.newString(bytes);
}

/// `valueToString` for what becomes UTF-8 outside of script (WebIDL `USVString`).
pub fn toUsvString(self: *Vm, val: Value) Error!*JsString {
    return try wellFormed(self, try self.valueToString(val));
}

/// UTF-8 decode of the Encoding standard, without a byte order mark: what is not UTF-8,
/// which halves of pairs are not either, becomes U+FFFD.
pub fn decodeUtf8(self: *Vm, bytes: []const u8) Error!*JsString {
    try self.chargeText(bytes.len);
    if (std.unicode.utf8ValidateSlice(bytes)) return try self.heap.newString(bytes);
    try self.chargeElements(bytes.len);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(self.backing);
    var i: usize = 0;
    while (i < bytes.len) {
        // A half of a pair, even cut short: each of its bytes is wrong for itself.
        const half = bytes[i] == 0xED and i + 1 < bytes.len and bytes[i + 1] >= 0xA0;
        const step = string.decode(bytes[i..]);
        const len = if (half) 1 else step.len;
        try out.appendSlice(self.backing, if (half or step.cp == null) "\u{FFFD}" else bytes[i..][0..len]);
        i += len;
    }
    return try self.heap.newString(out.items);
}

/// The first index of `needle` in `text` that is at least `start`.
pub fn indexOf(self: *Vm, text: *JsString, start: usize, needle: *JsString) Error!?usize {
    if (needle.len > text.len) return null;
    var steps: usize = 0;
    const found = string.indexOf(try unitsOf(self, text), start, try unitsOf(self, needle), &steps);
    try self.chargeScan(steps);
    return found;
}
