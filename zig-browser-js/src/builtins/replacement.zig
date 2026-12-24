//! Building the result of a replacement: ECMA-262 `GetSubstitution`.

const std = @import("std");
const common = @import("common.zig");
const regexp = @import("../regexp.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Units = value.string.Units;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// A string being built, which cannot outgrow the largest one there can be.
pub const Builder = struct {
    vm: *Vm,
    bytes: std.ArrayListUnmanaged(u8) = .empty,
    /// How much of the text that is replaced in has been dealt with.
    done: usize = 0,

    pub fn deinit(self: *Builder) void {
        self.bytes.deinit(self.vm.backing);
    }

    pub fn append(self: *Builder, part: Units) Error!void {
        const size = switch (part) {
            .ascii => |s| s.len,
            .wide => |s| std.unicode.calcWtf8Len(s),
        };
        if (self.bytes.items.len + size > self.vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
        try self.vm.chargeBytes(size);
        switch (part) {
            .ascii => |s| try self.bytes.appendSlice(self.vm.backing, s),
            .wide => |s| {
                try self.vm.chargeScan(s.len);
                const out = try self.bytes.addManyAsSlice(self.vm.backing, size);
                std.debug.assert(std.unicode.wtf16LeToWtf8(out, s) == size);
            },
        }
    }

    /// Append WTF-8.
    pub fn appendBytes(self: *Builder, bytes: []const u8) Error!void {
        if (self.bytes.items.len + bytes.len > self.vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
        try self.vm.chargeBytes(bytes.len);
        try self.bytes.appendSlice(self.vm.backing, bytes);
    }

    pub fn appendString(self: *Builder, s: *value.JsString) Error!void {
        try self.appendBytes(s.bytes);
    }

    pub fn finish(self: *Builder) Error!Value {
        // Halves of a pair that met are joined here.
        return .{ .string = try self.vm.heap.newString(self.bytes.items) };
    }
};

/// The groups of a match as script sees them.
pub const Values = struct {
    /// Strings or undefined.
    captures: []const Value = &.{},
    named: Value = .undefined,

    pub fn count(self: Values) usize {
        return self.captures.len;
    }

    pub fn append(self: Values, out: *Builder, i: usize) Error!void {
        if (self.captures[i] == .string) try out.appendString(self.captures[i].string);
    }

    pub fn hasNames(self: Values) bool {
        return self.named != .undefined;
    }

    pub fn appendNamed(self: Values, out: *Builder, name: Units) Error!void {
        const vm = out.vm;
        const key = Value{ .string = try value.string.fromUnits(&vm.heap, name) };
        const val = try vm.getProperty(self.named, key);
        if (val != .undefined) try out.appendString(try vm.valueToString(val));
    }
};

/// The groups of a match as parts of the text.
pub const Spans = struct {
    text: Units,
    code: *const regexp.Compiled,
    match: regexp.Match,

    pub fn count(self: Spans) usize {
        return self.match.captures.len - 1;
    }

    pub fn append(self: Spans, out: *Builder, i: usize) Error!void {
        const span = self.match.captures[i + 1];
        if (span.isMatched()) try out.append(self.text.slice(span.start, span.end));
    }

    pub fn hasNames(self: Spans) bool {
        return self.code.names.len > 0;
    }

    pub fn appendNamed(self: Spans, out: *Builder, name: Units) Error!void {
        const vm = out.vm;
        const wanted = try value.string.fromUnits(&vm.heap, name);
        try vm.chargeSearch(self.code.names.len, wanted.bytes.len);
        for (self.code.names) |candidate| {
            if (!std.mem.eql(u8, candidate.text, wanted.bytes)) continue;
            const group = self.match.matchedGroup(self.code, candidate) orelse return;
            return try self.append(out, group - 1);
        }
    }
};

/// Append `template` with what its `$` stand for, for `matched` at `start` of `text`.
/// `groups` is one of the above.
pub fn expand(out: *Builder, template: Units, text: Units, start: usize, matched: Units, groups: anytype) Error!void {
    const vm = out.vm;
    const end = @min(start +| matched.len(), text.len());
    var done: usize = 0;
    var i: usize = 0;
    while (i + 1 < template.len()) {
        if (template.at(i) != '$') {
            i += 1;
            continue;
        }
        const c = template.at(i + 1);
        var after = i + 2;
        const Part = union(enum) { text: Units, group: usize, name: Units };
        const part: Part = switch (c) {
            '$' => .{ .text = template.slice(i, i + 1) },
            '&' => .{ .text = matched },
            '`' => .{ .text = text.slice(0, start) },
            '\'' => .{ .text = text.slice(end, text.len()) },
            '0'...'9' => part: {
                var number: usize = c - '0';
                if (after < template.len()) switch (template.at(after)) {
                    '0'...'9' => |second| {
                        const both = number * 10 + (second - '0');
                        if (both >= 1 and both <= groups.count()) {
                            number = both;
                            after += 1;
                        }
                    },
                    else => {},
                };
                if (number == 0 or number > groups.count()) {
                    i += 2;
                    continue;
                }
                break :part .{ .group = number - 1 };
            },
            '<' => part: {
                if (!groups.hasNames()) {
                    i += 2;
                    continue;
                }
                var close = after;
                while (close < template.len() and template.at(close) != '>') close += 1;
                try vm.chargeScan(close - after);
                if (close == template.len()) {
                    // No later `$<` is closed either, but other parts can follow.
                    i += 2;
                    continue;
                }
                const name = template.slice(after, close);
                after = close + 1;
                break :part .{ .name = name };
            },
            else => {
                i += 1;
                continue;
            },
        };
        try out.append(template.slice(done, i));
        switch (part) {
            .text => |t| try out.append(t),
            .group => |n| try groups.append(out, n),
            .name => |n| try groups.appendNamed(out, n),
        }
        try vm.chargeElements(1);
        i = after;
        done = i;
    }
    try vm.chargeScan(template.len());
    try out.append(template.slice(done, template.len()));
}
