const std = @import("std");
const stylesheet = @import("stylesheet.zig");
const tokenizer = @import("tokenizer.zig");
const source_text = @import("source_text.zig");

const isIdentLike = source_text.isIdentLike;
const findMatchingParen = source_text.findMatchingParen;
const findTopLevelComma = source_text.findTopLevelComma;

pub const VarError = error{
    VarCycle,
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
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var resolver: Resolver = .{ .allocator = allocator, .a = arena.allocator(), .custom_props = custom_props, .limits = limits };
    defer resolver.deinit();
    var top: Resolver.Progress = .{ .is_property = false };
    try resolver.write(raw, 0, &top);
    return resolver.text.toOwnedSlice(allocator);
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
    return err == error.VarDepthExceeded or err == error.OutOfMemory;
}

/// Whether a fallback stands in for a property that failed with `err`.
fn hasNoValue(err: VarError) bool {
    return err == error.VarCycle or err == error.VarNotFound;
}

/// Finds the value of each property once, however many others name it. Only a property that is missing or in a cycle
/// lets a fallback stand in for it.
const Resolver = struct {
    /// For what grows, so that the smaller ones are given back.
    allocator: std.mem.Allocator,
    /// For the values, until the text is done.
    a: std.mem.Allocator,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
    /// What is written so far. Who fails takes back its part, so text that is not used takes no room.
    text: std.ArrayList(u8) = .empty,
    /// Those with variables, in the order they were found.
    known: std.ArrayList(Known) = .empty,
    places: std.StringHashMapUnmanaged(usize) = .empty,
    /// Those that may still turn out to be in a cycle with an earlier one (Tarjan's algorithm).
    open: std.ArrayList(usize) = .empty,
    /// The cycle that is gone through again for the height of one in it, and which time that is.
    cycle: ?usize = null,
    round: usize = 0,
    rounds: usize = 0,

    const Known = struct {
        raw: []const u8,
        is_open: bool = true,
        value: VarError![]const u8 = error.VarCycle,
        /// How many steps it goes down from here. The limit is for the whole way, which is longer for some than for
        /// others. Null for one in a cycle that was not yet where it was entered, as the way around is another from
        /// each.
        height: ?usize = null,
        /// The first that was found of the cycle it is in.
        cycle: ?usize = null,
        /// The last round it was seen in.
        round: usize = 0,
    };

    /// What is found out while a text is read.
    const Progress = struct {
        is_property: bool = true,
        deepest: usize = 0,
        /// The first of the open ones that it leads back to.
        earliest: usize = std.math.maxInt(usize),
    };

    /// Short enough to be read again each time instead of kept.
    const max_short = 64;

    fn deinit(self: *Resolver) void {
        self.text.deinit(self.allocator);
        self.known.deinit(self.allocator);
        self.places.deinit(self.allocator);
        self.open.deinit(self.allocator);
    }

    /// Adds `raw` with its variables replaced, or nothing when that fails. A property can be in a cycle through any of
    /// its references, so it goes on to the last one after it has failed.
    fn write(self: *Resolver, raw: []const u8, depth: usize, progress: *Progress) VarError!void {
        try self.reach(depth, progress);
        const start = self.text.items.len;
        var failed: ?VarError = null;
        var from: usize = 0;
        while (true) {
            const call = nextCall(raw, from) catch |err| {
                failed = failed orelse err;
                break;
            } orelse break;
            // What it refers to counts also when there is no room for the rest.
            const results = [_]VarError!void{
                self.append(start, raw[from..call.start]),
                self.writeReference(call, depth + 1, progress),
                self.append(start, ""),
            };
            for (results) |result| result catch |err| {
                if (endsAll(err) or !progress.is_property) return err;
                failed = failed orelse err;
            };
            if (failed != null) self.text.shrinkRetainingCapacity(start);
            from = call.end;
        }
        if (failed == null) self.append(start, raw[from..]) catch |err| {
            if (endsAll(err)) return err;
            failed = err;
        };
        if (failed) |err| {
            self.text.shrinkRetainingCapacity(start);
            return err;
        }
    }

    /// Adds the value of a `var()`.
    fn writeReference(self: *Resolver, call: Call, depth: usize, progress: *Progress) VarError!void {
        self.writeProperty(call.name, depth, progress) catch |err| {
            const fallback = call.fallback orelse return err;
            if (hasNoValue(err)) return self.write(fallback, depth, progress);
            // The fallback of one that is not valid has no use but for what it refers to.
            if (!endsAll(err) and progress.is_property) self.write(fallback, depth, progress) catch |other| if (endsAll(other)) return other;
            return err;
        };
    }

    /// Adds to the text that starts at `start`.
    fn append(self: *Resolver, start: usize, text: []const u8) VarError!void {
        if (self.text.items.len - start + text.len > self.limits.max_var_bytes) return error.VarOutputTooLarge;
        try self.text.appendSlice(self.allocator, text);
    }

    fn reach(self: *const Resolver, depth: usize, progress: *Progress) error{VarDepthExceeded}!void {
        if (depth > self.limits.max_var_depth) return error.VarDepthExceeded;
        progress.deepest = @max(progress.deepest, depth);
    }

    /// Adds the value of a property, or nothing when it has none.
    fn writeProperty(self: *Resolver, name: []const u8, depth: usize, progress: *Progress) VarError!void {
        if (self.places.get(name)) |at| return self.writeKnown(at, depth, progress);
        const raw = self.custom_props.get(name) orelse return error.VarNotFound;
        try self.reach(depth, progress);
        const start = self.text.items.len;
        if (try nextCall(raw, 0) == null) return self.append(start, raw);
        if (raw.len <= max_short and self.needsNoOther(raw)) {
            var own: Progress = .{};
            defer progress.deepest = @max(progress.deepest, own.deepest);
            return self.write(raw, depth, &own);
        }

        const at = self.known.items.len;
        try self.known.append(self.allocator, .{ .raw = raw });
        try self.places.put(self.allocator, name, at);
        try self.open.append(self.allocator, at);
        var own: Progress = .{};
        var failed: ?VarError = null;
        self.write(raw, depth, &own) catch |err| {
            if (endsAll(err)) return err;
            failed = err;
        };
        progress.deepest = @max(progress.deepest, own.deepest);
        const in_cycle = own.earliest <= at;
        if (in_cycle and (failed == null or hasNoValue(failed.?))) failed = error.VarCycle;
        if (failed != null) self.text.shrinkRetainingCapacity(start);
        if (own.earliest < at) {
            progress.earliest = @min(progress.earliest, own.earliest);
            return failed.?;
        }
        // It and all that is open after it are a cycle when something led back to it. Else it is the only one.
        while (true) {
            const last = self.open.pop().?;
            self.known.items[last].is_open = false;
            if (in_cycle) self.known.items[last].cycle = at;
            if (last == at) break;
        }
        const known = &self.known.items[at];
        known.height = own.deepest - depth;
        known.value = failed orelse try self.a.dupe(u8, self.text.items[start..]);
        if (failed) |err| return err;
    }

    fn writeKnown(self: *Resolver, at: usize, depth: usize, progress: *Progress) VarError!void {
        const known = &self.known.items[at];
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
            self.goAround(known, depth, &own) catch |err| {
                if (endsAll(err)) return err;
                known.value = err;
            };
            known.height = own.deepest - depth;
        }
        try self.reach(depth + known.height.?, progress);
        return self.append(self.text.items.len, try known.value);
    }

    /// Reads one in a cycle again, as if it and the others were not known. All that they refer to was found before, so
    /// none is added.
    fn goAround(self: *Resolver, known: *Known, depth: usize, progress: *Progress) VarError!void {
        known.round = self.round;
        const start = self.text.items.len;
        self.write(known.raw, depth, progress) catch |err| if (!hasNoValue(err)) return err;
        self.text.shrinkRetainingCapacity(start);
        return error.VarCycle;
    }

    /// Whether all that `raw` refers to is missing or without variables, so that it is in no cycle.
    fn needsNoOther(self: *const Resolver, raw: []const u8) bool {
        var from: usize = 0;
        while (nextCall(raw, from) catch return false) |call| : (from = call.end) {
            if (self.custom_props.get(call.name)) |value| if ((nextCall(value, 0) catch return false) != null) return false;
            if (call.fallback) |fallback| if (!self.needsNoOther(fallback)) return false;
        }
        return true;
    }
};
