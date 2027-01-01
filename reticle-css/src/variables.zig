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
    var resolver: Resolver = .{ .a = arena.allocator(), .custom_props = custom_props, .limits = limits };
    var top: Resolver.Progress = .{};
    return resolver.write(allocator, raw, 0, &top);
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
    var i = from;
    while (i + 4 <= raw.len) : (i += 1) {
        if (raw[i + 3] != '(' or !std.ascii.eqlIgnoreCase(raw[i .. i + 4], "var(") or (i > 0 and isIdentLike(raw[i - 1]))) continue;
        const close = findMatchingParen(raw, i + 3) orelse return error.InvalidVarSyntax;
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

fn appendReferencesAt(a: std.mem.Allocator, out: *std.ArrayList(Reference), raw: []const u8, depth: u8, limits: stylesheet.Limits) error{OutOfMemory}!void {
    if (depth > limits.max_var_depth) return;
    var from: usize = 0;
    while (nextCall(raw, from) catch return) |call| : (from = call.end) {
        const at = out.items.len;
        try out.append(a, .{ .name = call.name, .after = undefined });
        if (call.fallback) |fallback| try appendReferencesAt(a, out, fallback, depth + 1, limits);
        out.items[at].after = out.items.len;
    }
}

fn append(allocator: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8, limits: stylesheet.Limits) VarError!void {
    if (text.len > limits.max_var_bytes -| out.items.len) return error.VarOutputTooLarge;
    try out.appendSlice(allocator, text);
}

/// Finds the value of each property once, however many others name it. Only a property that is missing or in a cycle
/// lets a fallback stand in for it. All other errors end the whole, so none of them is ever kept as a value.
const Resolver = struct {
    /// For what is not needed after the text is done.
    a: std.mem.Allocator,
    custom_props: *const std.StringHashMap([]const u8),
    limits: stylesheet.Limits,
    /// Those with variables, in the order they were found.
    known: std.ArrayList(Known) = .empty,
    places: std.StringHashMapUnmanaged(usize) = .empty,
    /// Those that may still turn out to be in a cycle with an earlier one (Tarjan's algorithm).
    open: std.ArrayList(usize) = .empty,

    const Invalid = error{ VarCycle, VarNotFound };

    const Known = struct {
        is_open: bool = true,
        value: Invalid![]const u8 = error.VarCycle,
        /// How many steps it goes down from here. The limit is for the whole way, which is longer for some than for
        /// others.
        height: usize = 0,
    };

    /// What is found out while a text is read.
    const Progress = struct {
        deepest: usize = 0,
        /// The first of the open ones that it leads back to.
        earliest: usize = std.math.maxInt(usize),
    };

    fn write(self: *Resolver, allocator: std.mem.Allocator, raw: []const u8, depth: usize, progress: *Progress) VarError![]u8 {
        try self.reach(depth, progress);
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);

        var from: usize = 0;
        while (try nextCall(raw, from)) |call| : (from = call.end) {
            try append(allocator, &out, raw[from..call.start], self.limits);
            const text = self.valueOf(call.name, depth + 1, progress) catch |err| switch (err) {
                error.VarNotFound, error.VarCycle => try self.write(self.a, call.fallback orelse return err, depth + 1, progress),
                else => return err,
            };
            try append(allocator, &out, text, self.limits);
        }
        try append(allocator, &out, raw[from..], self.limits);
        return out.toOwnedSlice(allocator);
    }

    fn reach(self: *const Resolver, depth: usize, progress: *Progress) error{VarDepthExceeded}!void {
        if (depth > self.limits.max_var_depth) return error.VarDepthExceeded;
        progress.deepest = @max(progress.deepest, depth);
    }

    fn valueOf(self: *Resolver, name: []const u8, depth: usize, progress: *Progress) VarError![]const u8 {
        if (self.places.get(name)) |at| {
            const known = &self.known.items[at];
            if (known.is_open) {
                progress.earliest = @min(progress.earliest, at);
                return error.VarCycle;
            }
            try self.reach(depth + known.height, progress);
            return known.value;
        }
        const raw = self.custom_props.get(name) orelse return error.VarNotFound;
        try self.reach(depth, progress);
        if (try nextCall(raw, 0) == null) {
            if (raw.len > self.limits.max_var_bytes) return error.VarOutputTooLarge;
            return raw;
        }

        const at = self.known.items.len;
        try self.known.append(self.a, .{});
        try self.places.put(self.a, name, at);
        try self.open.append(self.a, at);
        var own: Progress = .{};
        const value: Invalid![]const u8 = self.write(self.a, raw, depth, &own) catch |err| switch (err) {
            error.VarNotFound, error.VarCycle => |invalid| invalid,
            else => return err,
        };
        progress.deepest = @max(progress.deepest, own.deepest);
        if (own.earliest < at) {
            progress.earliest = @min(progress.earliest, own.earliest);
            return error.VarCycle;
        }
        // It and all that is open after it are a cycle when something led back to it. Else it is the only one.
        while (true) {
            const last = self.open.pop().?;
            self.known.items[last].is_open = false;
            self.known.items[last].height = own.deepest - depth;
            if (last == at) break;
        }
        if (own.earliest != at) self.known.items[at].value = value;
        return self.known.items[at].value;
    }
};
