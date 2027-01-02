const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const tokenizer = @import("tokenizer.zig");
const source_text = @import("source_text.zig");

const isIdentLike = source_text.isIdentLike;
const findMatchingParen = source_text.findMatchingParen;
const findTopLevelComma = source_text.findTopLevelComma;

pub const VarError = error{
    VarCycle,
    /// The properties in a cycle name each other so often that it takes too long to find how deep each goes.
    VarCycleTooLarge,
    VarDepthExceeded,
    VarOutputTooLarge,
    VarNotFound,
    InvalidVarSyntax,
    OutOfMemory,
};

/// `raw` with the values of `custom_props` in place of each `var()`. Those can have variables too. A property that is
/// part of itself has no value (CSS Variables 1, 2.3), so who needs it gets the fallback.
pub fn resolveVars(
    allocator: std.mem.Allocator,
    raw: []const u8,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
) VarError![]u8 {
    var resolver: Resolver = .{ .allocator = allocator, .custom_props = custom_props, .limits = limits };
    defer resolver.deinit();
    var top: Resolver.Progress = .{ .is_property = false };
    const text = try allocator.alloc(u8, try resolver.measure(raw, 0, &top));
    var out: std.ArrayList(u8) = .initBuffer(text);
    resolver.write(&out, raw);
    std.debug.assert(out.items.len == text.len);
    return text;
}

fn isValidCustomPropName(name: []const u8) bool {
    if (!std.mem.startsWith(u8, name, "--") or name.len <= 2) return false;
    for (name[2..]) |c| {
        if (tokenizer.isWhitespace(c)) return false;
        if (c == '(' or c == ')' or c == ',' or c == ';' or c == ':' or c == '"' or c == '\'' or c == '{' or c == '}') {
            return false;
        }
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

const Call = struct { start: usize, end: usize, name: []const u8, fallback: ?[]const u8 };

/// The first `var()` in `raw` from `from` on.
fn nextCall(raw: []const u8, from: usize) error{InvalidVarSyntax}!?Call {
    var next = from + 3;
    while (std.mem.findScalarPos(u8, raw, next, '(')) |open| : (next = open + 1) {
        const i = open - 3;
        if (!std.ascii.eqlIgnoreCase(raw[i .. i + 4], "var(") or (i > 0 and isIdentLike(raw[i - 1]))) continue;
        const close = findMatchingParen(raw, open) orelse return error.InvalidVarSyntax;
        const inner = source_text.trimCss(raw[i + 4 .. close]);
        const comma = findTopLevelComma(inner);
        const name = source_text.trimCss(if (comma) |at| inner[0..at] else inner);
        if (!isValidCustomPropName(name)) return error.InvalidVarSyntax;
        return .{
            .start = i,
            .end = close + 1,
            .name = name,
            .fallback = if (comma) |at| source_text.trimCss(inner[at + 1 ..]) else null,
        };
    }
    return null;
}

/// A custom property that a value may need.
pub const Reference = struct {
    name: []const u8,
    /// Where to go on in the list when it has a value, past what its fallback refers to.
    after: usize,
};

/// Appends what `raw` refers to, each name before those in its fallback. Ends early where
/// `resolveVars` would fail.
pub fn appendReferences(a: std.mem.Allocator, out: *std.ArrayList(Reference), raw: []const u8, limits: stylesheet.Limits) error{OutOfMemory}!void {
    return appendReferencesAt(a, out, raw, 0, limits);
}

fn appendReferencesAt(a: std.mem.Allocator, out: *std.ArrayList(Reference), raw: []const u8, depth: usize, limits: stylesheet.Limits) error{OutOfMemory}!void {
    if (depth > limits.max_var_depth) return;
    var from: usize = 0;
    while (nextCall(raw, from) catch return) |call| : (from = call.end) {
        const at = out.items.len;
        try out.append(a, .{ .name = call.name, .after = undefined });
        if (call.fallback) |fallback| try appendReferencesAt(a, out, fallback, depth + 1, limits);
        out.items[at].after = out.items.len;
    }
}

/// Whether `err` ends the whole. All others are of one property, which has no text then.
fn endsAll(err: VarError) bool {
    return err == error.VarDepthExceeded or err == error.VarCycleTooLarge or err == error.OutOfMemory;
}

/// Whether a fallback stands in for a property that failed with `err`.
fn hasNoValue(err: VarError) bool {
    return err == error.VarCycle or err == error.VarNotFound;
}

/// Finds how long the value of each property is, once, however many others name it, and then writes what is needed.
/// Only a property that is missing or in a cycle lets a fallback stand in for it.
const Resolver = struct {
    allocator: std.mem.Allocator,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
    /// Those with variables, and those that are too long or slow to read again, in the order they were found.
    known: std.StringArrayHashMapUnmanaged(Known) = .empty,
    /// Those that may still turn out to be in a cycle with an earlier one (Tarjan's algorithm).
    open: std.ArrayList(usize) = .empty,
    /// The cycle that is gone through again for the height of one in it, and which time that is.
    cycle: ?usize = null,
    round: usize = 0,
    rounds: usize = 0,
    /// The bytes that were read again for that.
    reread: usize = 0,

    const Known = struct {
        raw: []const u8,
        is_open: bool = true,
        /// Of its value.
        length: VarError!usize = error.VarCycle,
        /// Where its value is in the text, once it was written.
        start: ?usize = null,
        /// How many steps it goes down from here. The limit is for the whole way, which is longer for some than for
        /// others. Null for one in a cycle that was not yet where it was entered, as the way around is another from
        /// each.
        height: ?u8 = null,
        /// The first that was found of the cycle it is in.
        cycle: ?usize = null,
        /// The last round it was seen in.
        round: usize = 0,
    };

    /// What is found out while a text is read.
    const Progress = struct {
        is_property: bool = true,
        /// Whether all that it refers to is read again each time.
        is_quick: bool = false,
        deepest: usize = 0,
        /// The first of the open ones that it leads back to.
        earliest: usize = std.math.maxInt(usize),
    };

    /// After so many, a property is read again each time instead of kept when it and all that it refers to are no longer
    /// than `max_quick`. So a lot of small ones take no memory.
    const min_kept = 32;
    const max_quick = 64;

    /// The way around a cycle is another one from each property in it, and a style sheet decides how many there are.
    const max_reread = 512 << 10;

    fn deinit(self: *Resolver) void {
        self.known.deinit(self.allocator);
        self.open.deinit(self.allocator);
    }

    /// The length of `raw` with its variables replaced. A property can be in a cycle through any of its references, so
    /// it goes on to the last one after it has failed.
    fn measure(self: *Resolver, raw: []const u8, depth: usize, progress: *Progress) VarError!usize {
        try self.reach(depth, progress);
        try self.countAgain(raw);
        var length: VarError!usize = 0;
        var from: usize = 0;
        while (true) {
            const next = nextCall(raw, from) catch |err| {
                _ = try length;
                return err;
            };
            const end = if (next) |call| call.start else raw.len;
            try self.add(&length, end - from, progress);
            const call = next orelse return length;
            try self.add(&length, self.measureReference(call, depth + 1, progress), progress);
            from = call.end;
        }
    }

    /// Adds a part to a length. The first error stays, and is returned when there is no need to go on.
    fn add(self: *const Resolver, length: *VarError!usize, part: VarError!usize, progress: *const Progress) VarError!void {
        if (part) |more| {
            const before = length.* catch return;
            length.* = if (more > self.limits.max_var_bytes - before) error.VarOutputTooLarge else before + more;
        } else |err| {
            if (endsAll(err)) return err;
            if (length.*) |_| length.* = err else |_| {}
        }
        if (!progress.is_property) _ = try length.*;
    }

    /// The length of the value of a `var()`.
    fn measureReference(self: *Resolver, call: Call, depth: usize, progress: *Progress) VarError!usize {
        return self.measureProperty(call.name, depth, progress) catch |err| {
            const fallback = call.fallback orelse return err;
            if (hasNoValue(err)) return self.measure(fallback, depth, progress);
            // The fallback of one that is not valid has no use but for what it refers to.
            if (!endsAll(err) and progress.is_property) {
                if (self.measure(fallback, depth, progress)) |_| {} else |other| if (endsAll(other)) return other;
            }
            return err;
        };
    }

    fn reach(self: *const Resolver, depth: usize, progress: *Progress) error{VarDepthExceeded}!void {
        if (depth > self.limits.max_var_depth) return error.VarDepthExceeded;
        progress.deepest = @max(progress.deepest, depth);
    }

    /// Counts what is read in another round through a cycle.
    fn countAgain(self: *Resolver, raw: []const u8) error{VarCycleTooLarge}!void {
        if (self.cycle == null) return;
        if (raw.len > max_reread - self.reread) return error.VarCycleTooLarge;
        self.reread += raw.len;
    }

    fn measureProperty(self: *Resolver, name: []const u8, depth: usize, progress: *Progress) VarError!usize {
        if (!progress.is_quick) if (self.known.getIndex(name)) |at| return self.measureKnown(at, depth, progress);
        const raw = self.custom_props.get(name) orelse return error.VarNotFound;
        try self.reach(depth, progress);
        // One that is too long or slow to read is kept, so that it is read once.
        if (raw.len <= self.limits.max_var_bytes and !isSlow(raw)) {
            try self.countAgain(raw);
            if (raw.len > max_quick or try nextCall(raw, 0) == null) return raw.len;
            var left: usize = max_quick;
            if (progress.is_quick or (self.known.count() >= min_kept and self.isQuick(raw, &left))) {
                var own: Progress = .{ .is_quick = true };
                defer progress.deepest = @max(progress.deepest, own.deepest);
                return self.measure(raw, depth, &own);
            }
        }

        const at = self.known.count();
        try self.known.putNoClobber(self.allocator, name, .{ .raw = raw });
        try self.open.append(self.allocator, at);
        var own: Progress = .{};
        var length = self.measure(raw, depth, &own);
        if (length) |_| {} else |err| if (endsAll(err)) return err;
        progress.deepest = @max(progress.deepest, own.deepest);
        const in_cycle = own.earliest <= at;
        if (in_cycle) length = withoutValue(length);
        if (own.earliest < at) {
            progress.earliest = @min(progress.earliest, own.earliest);
            return length;
        }
        // It and all that is open after it are a cycle when something led back to it. Else it is the only one.
        while (true) {
            const last = self.open.pop().?;
            self.known.values()[last].is_open = false;
            if (in_cycle) self.known.values()[last].cycle = at;
            if (last == at) break;
        }
        const known = &self.known.values()[at];
        known.height = @intCast(own.deepest - depth);
        known.length = length;
        return length;
    }

    fn measureKnown(self: *Resolver, at: usize, depth: usize, progress: *Progress) VarError!usize {
        const known = &self.known.values()[at];
        if (known.is_open) {
            progress.earliest = @min(progress.earliest, at);
            return error.VarCycle;
        }
        if (known.cycle != null and known.cycle == self.cycle) {
            if (known.round == self.round) return error.VarCycle;
            return self.goAround(known, depth, progress);
        }
        if (known.height == null) {
            const outer_cycle = self.cycle;
            const outer_round = self.round;
            defer {
                self.cycle = outer_cycle;
                self.round = outer_round;
            }
            self.rounds += 1;
            self.cycle = known.cycle;
            self.round = self.rounds;
            var own: Progress = .{};
            const length = self.goAround(known, depth, &own);
            if (length) |_| {} else |err| if (endsAll(err)) return err;
            known.length = length;
            known.height = @intCast(own.deepest - depth);
        }
        try self.reach(depth + known.height.?, progress);
        return known.length;
    }

    /// Reads one in a cycle again, as if it and the others were not known. All that they refer to was found before, so
    /// none is added.
    fn goAround(self: *Resolver, known: *Known, depth: usize, progress: *Progress) VarError!usize {
        known.round = self.round;
        return withoutValue(self.measure(known.raw, depth, progress));
    }

    /// What one in a cycle has in place of `length`.
    fn withoutValue(length: VarError!usize) VarError {
        return if (length) |_| error.VarCycle else |err| if (hasNoValue(err)) error.VarCycle else err;
    }

    /// Whether it takes long to find out if `raw` has variables. What has no parenthesis has none.
    fn isSlow(raw: []const u8) bool {
        return raw.len > max_quick and std.mem.findScalar(u8, raw, '(') != null;
    }

    /// Whether `value` and all that it may refer to have `left` bytes at most, without those that have no variables. Then
    /// it is in no cycle, as that has no end.
    fn isQuick(self: *const Resolver, value: []const u8, left: *usize) bool {
        if (value.len > left.*) return false;
        left.* -= value.len;
        return self.needsQuick(value, left);
    }

    /// Whether that is so for all that `raw` may refer to.
    fn needsQuick(self: *const Resolver, raw: []const u8, left: *usize) bool {
        var from: usize = 0;
        while (nextCall(raw, from) catch return false) |call| : (from = call.end) {
            if (self.custom_props.get(call.name)) |value| {
                if (value.len > self.limits.max_var_bytes or isSlow(value)) return false;
                // It has a value for sure, so the fallback is not used.
                if (value.len > max_quick or (nextCall(value, 0) catch return false) == null) continue;
                if (!self.isQuick(value, left)) return false;
            }
            if (call.fallback) |fallback| if (!self.needsQuick(fallback, left)) return false;
        }
        return true;
    }

    /// Writes `raw` with its variables replaced. It was measured, so it has a value and there is room for it.
    fn write(self: *Resolver, out: *std.ArrayList(u8), raw: []const u8) void {
        var from: usize = 0;
        while (nextCall(raw, from) catch unreachable) |call| : (from = call.end) {
            out.appendSliceAssumeCapacity(raw[from..call.start]);
            if (!self.writeProperty(out, call.name)) self.write(out, call.fallback.?);
        }
        out.appendSliceAssumeCapacity(raw[from..]);
    }

    /// Returns whether it has a value.
    fn writeProperty(self: *Resolver, out: *std.ArrayList(u8), name: []const u8) bool {
        if (self.known.getIndex(name)) |at| {
            const known = &self.known.values()[at];
            const length = known.length catch return false;
            if (known.start) |start| {
                out.appendSliceAssumeCapacity(out.items[start..][0..length]);
            } else {
                known.start = out.items.len;
                self.write(out, known.raw);
            }
            return true;
        }
        const raw = self.custom_props.get(name) orelse return false;
        if ((nextCall(raw, 0) catch return false) == null) {
            out.appendSliceAssumeCapacity(raw);
            return true;
        }
        // It was not kept whether this one has a value.
        var own: Progress = .{ .is_quick = true };
        _ = self.measure(raw, 0, &own) catch return false;
        self.write(out, raw);
        return true;
    }
};
