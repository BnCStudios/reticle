const std = @import("std");
pub const registered = @import("registered_properties.zig");

pub const max_properties = 24;
pub const max_compact_properties = 512;
pub const max_compact_expanded_bytes = 64 * 1024;
const max_compact_dependency_depth = 48;
pub const max_tokens = 1024;
pub const max_expanded_bytes = 4096;
const max_nesting = 16;
const max_reference_depth = 16;
const spaces = " \t\r\n\x0c";

pub const Error = error{ InvalidSyntax, UnsupportedValue, VariableLimit, UnsupportedPropertyRegistration };
pub const Property = struct { name: []const u8, value: ?[]const u8 };
pub const Input = struct {
    name: []const u8,
    raw: []const u8,
    priority: u32 = 0,
};

pub fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, spaces);
}

pub fn isName(raw: []const u8) bool {
    if (!std.mem.startsWith(u8, raw, "--") or raw.len < 3 or raw.len > 64) return false;
    for (raw[2..]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    return true;
}

pub fn legacyMarkerLength(raw: []const u8) ?usize {
    if (std.mem.startsWith(u8, raw, "<!--")) return 4;
    if (std.mem.startsWith(u8, raw, "-->")) return 3;
    return null;
}

const Tokens = struct {
    stack: [max_nesting]u8 = undefined,
    level: usize = 0,
    quote: ?u8 = null,
    escaping: bool = false,

    fn feed(self: *Tokens, c: u8) Error!void {
        if (self.quote) |q| {
            if (self.escaping) {
                self.escaping = false;
            } else if (c == '\\') {
                self.escaping = true;
            } else if (c == q) {
                self.quote = null;
            } else if (c == '\n' or c == '\r' or c == '\x0c') return error.InvalidSyntax;
            return;
        }
        switch (c) {
            '\'', '"' => self.quote = c,
            '(', '[' => {
                if (self.level == max_nesting) return error.VariableLimit;
                self.stack[self.level] = if (c == '(') ')' else ']';
                self.level += 1;
            },
            ')', ']' => {
                if (self.level == 0 or self.stack[self.level - 1] != c) return error.InvalidSyntax;
                self.level -= 1;
            },
            '{', '}', '\\' => return error.UnsupportedValue,
            else => {},
        }
    }

    fn markerLength(self: Tokens, raw: []const u8) ?usize {
        return if (self.quote == null) legacyMarkerLength(raw) else null;
    }

    fn top(self: Tokens) bool {
        return self.level == 0 and self.quote == null;
    }

    fn finish(self: Tokens) Error!void {
        if (!self.top()) return error.InvalidSyntax;
    }
};

/// Split style declarations on component-level semicolons, never semicolons
/// inside a variable fallback or quoted token.
pub fn declarationEnd(raw: []const u8) Error!usize {
    var tokens: Tokens = .{};
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (tokens.markerLength(raw[i..])) |len| {
            i += len - 1;
            continue;
        }
        if (raw[i] == ';' and tokens.top()) return i;
        try tokens.feed(raw[i]);
    }
    try tokens.finish();
    return raw.len;
}

pub fn importantAt(raw: []const u8) Error!?usize {
    var tokens: Tokens = .{};
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (tokens.markerLength(raw[i..])) |len| {
            i += len - 1;
            continue;
        }
        if (raw[i] == '!' and tokens.top()) return i;
        try tokens.feed(raw[i]);
    }
    try tokens.finish();
    return null;
}

pub const Reference = struct { name: []const u8, fallback: ?[]const u8 };

fn ref(raw: []const u8) Error!Reference {
    if (raw.len < 5 or raw[raw.len - 1] != ')') return error.InvalidSyntax;
    const inside = raw[4 .. raw.len - 1];
    var comma: ?usize = null;
    var tokens: Tokens = .{};
    var i: usize = 0;
    while (i < inside.len) : (i += 1) {
        if (tokens.markerLength(inside[i..])) |len| {
            i += len - 1;
            continue;
        }
        const c = inside[i];
        if (tokens.top()) switch (c) {
            ',' => if (comma == null) {
                comma = i;
            },
            '!', ';' => return error.InvalidSyntax,
            else => {},
        };
        try tokens.feed(c);
    }
    try tokens.finish();
    const name = trim(inside[0 .. comma orelse inside.len]);
    if (!isName(name)) return error.InvalidSyntax;
    return .{ .name = name, .fallback = if (comma) |sep| trim(inside[sep + 1 ..]) else null };
}

pub fn reference(raw: []const u8) Error!?Reference {
    const value = trim(raw);
    if (try nextReference(value, 0)) |span| {
        if (span.begin == 0 and span.end == value.len) return try ref(value);
    }
    return null;
}

const Span = struct { begin: usize, end: usize };

fn wordByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c >= 0x80;
}

fn skipComment(value: []const u8, i: usize) Error!?usize {
    if (!std.mem.startsWith(u8, value[i..], "/*")) return null;
    return (std.mem.indexOfPos(u8, value, i + 2, "*/") orelse return error.InvalidSyntax) + 2;
}

fn functionEnd(value: []const u8, open: usize) Error!usize {
    var state: Tokens = .{};
    var i = open;
    while (i < value.len) {
        if (state.quote == null) {
            if (try skipComment(value, i)) |after| {
                i = after;
                continue;
            }
        }
        try state.feed(value[i]);
        i += 1;
        if (state.top()) return i;
    }
    return error.InvalidSyntax;
}

/// Locate a real function token, not a substring in an identifier, string,
/// hash, at-keyword or url token. Unsupported escapes are not interpreted.
fn nextReference(value: []const u8, begin: usize) Error!?Span {
    var i = begin;
    var state: Tokens = .{};
    while (i < value.len) {
        const c = value[i];
        if (state.quote != null or c == '\'' or c == '"') {
            try state.feed(c);
            i += 1;
            continue;
        }
        if (try skipComment(value, i)) |after| {
            i = after;
            continue;
        }
        if (legacyMarkerLength(value[i..])) |bytes| {
            i += bytes;
            continue;
        }
        if (c == '\\') return error.UnsupportedValue;
        const start = i;
        if (c == '#' or c == '@') i += 1;
        while (i < value.len and wordByte(value[i])) i += 1;
        if (i == start) {
            i += 1;
            continue;
        }
        if (i == value.len or value[i] != '(') continue;
        const word = value[start..i];
        if (std.ascii.eqlIgnoreCase(word, "var")) return .{ .begin = start, .end = try functionEnd(value, i) };
        if (std.ascii.eqlIgnoreCase(word, "url")) i = try functionEnd(value, i);
    }
    return null;
}

fn append(storage: []u8, used: *usize, bytes: []const u8) Error!void {
    if (bytes.len > storage.len - used.*) return error.VariableLimit;
    @memcpy(storage[used.*..][0..bytes.len], bytes);
    used.* += bytes.len;
}

const Entry = struct {
    name: []const u8,
    value: ?[]const u8,
    priority: u32 = 0,
    state: enum { pending, visiting, ready, cyclic },
};

const Storage = union(enum) {
    legacy: struct {
        entries: [max_properties]Entry = undefined,
        expanded: [max_expanded_bytes]u8 = undefined,
    },
    compact: struct { entries: []Entry, expanded: []u8 },
};

pub const Resolver = struct {
    registrations: []const registered.Registration = &.{},
    parent: []const Property,
    storage: Storage = .{ .legacy = .{} },
    len: usize = 0,
    path: [max_compact_dependency_depth]usize = undefined,
    depth: usize = 0,
    expanded_len: usize = 0,

    pub fn init(parent: []const Property) Error!Resolver {
        if (parent.len > max_properties) return error.VariableLimit;
        var result: Resolver = .{ .parent = parent };
        result.copyParent();
        return result;
    }

    /// Returned scratch owns two allocations; do not copy it after init.
    /// `finish` relocates computed slices into independent caller-owned storage.
    pub fn initCompact(parent: []const Property, allocator: std.mem.Allocator) (Error || error{OutOfMemory})!Resolver {
        if (parent.len > max_compact_properties) return error.VariableLimit;
        const owned_entries = try allocator.alloc(Entry, max_compact_properties);
        errdefer allocator.free(owned_entries);
        const owned_expansion = try allocator.alloc(u8, max_compact_expanded_bytes);
        var result: Resolver = .{ .parent = parent, .storage = .{ .compact = .{
            .entries = owned_entries,
            .expanded = owned_expansion,
        } } };
        result.copyParent();
        return result;
    }

    pub fn deinitCompact(self: *Resolver, allocator: std.mem.Allocator) void {
        switch (self.storage) {
            .legacy => return,
            .compact => |store| {
                allocator.free(store.expanded);
                allocator.free(store.entries);
                self.* = undefined;
            },
        }
    }

    fn copyParent(self: *Resolver) void {
        const items = self.entries();
        for (self.parent, 0..) |p, i| items[i] = .{ .name = p.name, .value = p.value, .state = .ready };
        self.len = self.parent.len;
    }

    pub fn applyRegistrations(self: *Resolver, regs: []const registered.Registration) Error!void {
        try self.applyRegistrationsFor(regs, false);
    }

    pub fn applyRegistrationsFor(self: *Resolver, regs: []const registered.Registration, sparse_invalid_defaults: bool) Error!void {
        self.registrations = regs;
        for (regs) |reg| {
            const items = self.entries();
            const default = self.defaultValue(reg);
            const i = self.find(reg.name) orelse b: {
                // An unbacked universal registration with no computed
                // default represents guaranteed-invalid. Its registration
                // stays available for a later author declaration; an absent
                // resolver entry has the same var() substitution behavior.
                if (sparse_invalid_defaults and reg.syntax == .universal and default == null) continue;
                if (self.len == items.len) return error.VariableLimit;
                defer self.len += 1;
                break :b self.len;
            };
            items[i] = .{ .name = reg.name, .state = .ready, .value = default };
        }
    }

    fn registration(self: *const Resolver, name: []const u8) ?registered.Registration {
        for (self.registrations) |reg| if (std.mem.eql(u8, name, reg.name)) return reg;
        return null;
    }

    const Inherited = struct { value: ?[]const u8 };
    fn inherited(self: *const Resolver, name: []const u8) ?Inherited {
        for (self.parent) |item| if (std.mem.eql(u8, item.name, name)) return .{ .value = item.value };
        return null;
    }

    fn defaultValue(self: *const Resolver, reg: registered.Registration) ?[]const u8 {
        if (reg.inherits) if (self.inherited(reg.name)) |p| return p.value;
        return reg.initial;
    }

    fn registeredValue(self: *Resolver, reg: registered.Registration, value: ?[]const u8) Error!?[]const u8 {
        // Chromium retains the guaranteed-invalid token for failed universal
        // substitution; only typed registrations reset after this failure.
        const raw = value orelse return if (reg.syntax == .universal) null else self.defaultValue(reg);
        if (std.ascii.eqlIgnoreCase(raw, "inherit")) {
            if (self.inherited(reg.name)) |p| return p.value;
            return reg.initial;
        }
        if (std.ascii.eqlIgnoreCase(raw, "initial")) return reg.initial;
        if (std.ascii.eqlIgnoreCase(raw, "unset") or std.ascii.eqlIgnoreCase(raw, "revert"))
            return self.defaultValue(reg);
        if (std.ascii.eqlIgnoreCase(raw, "revert-layer")) return error.UnsupportedPropertyRegistration;
        return switch (registered.compute(reg.syntax, raw)) {
            .borrowed => |bytes| bytes,
            .encoded => |serial| b: {
                const at = self.expanded_len;
                const space = self.expanded();
                try append(space, &self.expanded_len, serial.slice());
                break :b space[at..self.expanded_len];
            },
            .invalid => self.defaultValue(reg),
            .unsupported => error.UnsupportedPropertyRegistration,
        };
    }

    fn entries(self: *Resolver) []Entry {
        return switch (self.storage) {
            .legacy => |*store| &store.entries,
            .compact => |store| store.entries,
        };
    }

    fn expanded(self: *Resolver) []u8 {
        return switch (self.storage) {
            .legacy => |*store| &store.expanded,
            .compact => |store| store.expanded,
        };
    }

    fn find(self: *Resolver, name: []const u8) ?usize {
        for (self.entries()[0..self.len], 0..) |p, i|
            if (std.mem.eql(u8, p.name, name)) return i;
        return null;
    }

    pub fn put(self: *Resolver, value: Input, priority: u32) Error!void {
        const items = self.entries();
        const i = self.find(value.name) orelse b: {
            if (self.len == items.len) return error.VariableLimit;
            const i = self.len;
            self.len += 1;
            items[i] = .{ .name = value.name, .value = null, .state = .ready };
            break :b i;
        };
        if (priority < items[i].priority) return;
        items[i] = .{ .name = value.name, .value = value.raw, .priority = priority, .state = .pending };
    }

    fn applyWideKeyword(self: *const Resolver, name: []const u8, raw: ?[]const u8) ?[]const u8 {
        const value = raw orelse return null;
        if (std.ascii.eqlIgnoreCase(value, "initial")) return null;
        if (std.ascii.eqlIgnoreCase(value, "inherit") or std.ascii.eqlIgnoreCase(value, "unset")) {
            for (self.parent) |p| if (std.mem.eql(u8, p.name, name)) return p.value;
            return null;
        }
        return value;
    }

    fn cycleValue(self: *const Resolver, name: []const u8) ?[]const u8 {
        const reg = self.registration(name) orelse return null;
        return if (reg.syntax == .universal) null else self.defaultValue(reg);
    }

    fn resolveEntry(self: *Resolver, i: usize) Error!?[]const u8 {
        const items = self.entries();
        switch (items[i].state) {
            .ready => return items[i].value,
            .cyclic => return self.cycleValue(items[i].name),
            .visiting => {
                for (self.path[0..self.depth], 0..) |p, start| {
                    if (p != i) continue;
                    for (self.path[start..self.depth]) |index| items[index].state = .cyclic;
                    return null;
                }
                unreachable;
            },
            .pending => {},
        }
        const path_bound: usize = if (self.storage == .compact) max_compact_dependency_depth else max_properties;
        if (self.depth == path_bound) return error.VariableLimit;
        self.path[self.depth] = i;
        self.depth += 1;
        defer self.depth -= 1;
        items[i].state = .visiting;
        var scratch: [max_tokens]u8 = undefined;
        const read = try self.resolve(items[i].value.?, 0, &scratch);
        const reg = self.registration(items[i].name);
        if (items[i].state == .cyclic) return self.cycleValue(items[i].name);
        const value = if (reg) |r| try self.registeredValue(r, read) else self.applyWideKeyword(items[i].name, read);
        const stored = if (value) |resolved| b: {
            if (!pointsInside(resolved, &scratch)) break :b resolved;
            const start = self.expanded_len;
            const space = self.expanded();
            try append(space, &self.expanded_len, resolved);
            break :b space[start..self.expanded_len];
        } else null;
        items[i].value = stored;
        items[i].state = .ready;
        return stored;
    }

    fn pointsInside(value: []const u8, storage: []const u8) bool {
        const ptr = @intFromPtr(value.ptr);
        const start = @intFromPtr(storage.ptr);
        if (ptr < start) return false;
        const offset = ptr - start;
        return offset <= storage.len and value.len <= storage.len - offset;
    }

    fn resolveTerm(self: *Resolver, term: Reference, depth: usize, scratch: []u8) Error!?[]const u8 {
        // Stock Chromium substitutes a present typed value without applying
        // the syntax check to an otherwise-unused fallback (unlike the TR
        // §2.7.1 wording). Preserve the measured browser behavior.
        if (self.find(term.name)) |i| if (try self.resolveEntry(i)) |resolved| return resolved;
        if (term.fallback) |fallback| return self.resolve(fallback, depth + 1, scratch);
        return null;
    }

    pub fn resolve(self: *Resolver, raw: []const u8, depth: usize, scratch: []u8) Error!?[]const u8 {
        if (depth > max_reference_depth or raw.len > max_tokens) return error.VariableLimit;
        const value = trim(raw);
        var span = try nextReference(value, 0) orelse return value;
        if (span.begin == 0 and span.end == value.len) return self.resolveTerm(try ref(value), depth, scratch);

        var offset: usize = 0;
        var used: usize = 0;
        while (true) {
            try append(scratch, &used, value[offset..span.begin]);
            var term_scratch: [max_tokens]u8 = undefined;
            const replacement = (try self.resolveTerm(try ref(value[span.begin..span.end]), depth, &term_scratch)) orelse return null;
            // Prevent numerals/identifiers from merging across a var token.
            try append(scratch, &used, " ");
            try append(scratch, &used, replacement);
            try append(scratch, &used, " ");
            offset = span.end;
            span = (try nextReference(value, offset)) orelse break;
        }
        try append(scratch, &used, value[offset..]);
        return trim(scratch[0..used]);
    }

    pub fn finish(self: *Resolver, out: []Property, allocator: std.mem.Allocator) (Error || error{OutOfMemory})![]const u8 {
        if (out.len != self.len) return error.VariableLimit;
        for (0..self.len) |i| _ = try self.resolveEntry(i);
        // Allocate before publishing any values; a failed relocation never
        // leaves caller-owned property slots pointing into resolver scratch.
        const expanded_bytes = self.expanded()[0..self.expanded_len];
        const storage = if (expanded_bytes.len == 0) &.{} else try allocator.dupe(u8, expanded_bytes);
        for (out, self.entries()[0..self.len]) |*p, item| {
            // A cycle retains its raw spelling in scratch for diagnostics,
            // but the computed custom property value is guaranteed-invalid.
            const value = if (item.state == .cyclic) self.cycleValue(item.name) else if (item.value) |original| blk: {
                if (expanded_bytes.len == 0 or !pointsInside(original, expanded_bytes)) break :blk original;
                const offset = @intFromPtr(original.ptr) - @intFromPtr(expanded_bytes.ptr);
                break :blk storage[offset..][0..original.len];
            } else null;
            p.* = .{ .name = item.name, .value = value };
        }
        return storage;
    }
};

test "wide keyword substitution uses the parent value of the receiving property" {
    const parent = [_]Property{.{ .name = "--color", .value = "green" }};
    var resolver = try Resolver.init(&parent);
    var scratch: [max_tokens]u8 = undefined;
    try resolver.put(.{ .name = "--color", .raw = "var(--missing,unset)" }, 1);
    try std.testing.expectEqualStrings("green", (try resolver.resolve("var(--color,red)", 0, &scratch)).?);
    try resolver.put(.{ .name = "--color", .raw = "var(--missing,initial)" }, 2);
    try std.testing.expectEqualStrings("red", (try resolver.resolve("var(--color,red)", 0, &scratch)).?);
    try resolver.put(.{ .name = "--different", .raw = "var(--missing,inherit)" }, 1);
    try std.testing.expectEqualStrings("blue", (try resolver.resolve("var(--different,blue)", 0, &scratch)).?);
}

test "CDO keeps its exclamation mark out of priority and var fallback parsing" {
    try std.testing.expectEqual(@as(?usize, null), try importantAt("<!--"));
    try std.testing.expectEqual(@as(?usize, 5), try importantAt("<!-- !important"));
    const value = (try reference("var(--tone, <!--)")).?;
    try std.testing.expectEqualStrings("<!--", value.fallback.?);
}

test "compact resolver preserves computed parent values and late priority past 117 entries" {
    const a = std.testing.allocator;
    var tokens: [max_tokens]u8 = undefined;
    var names: [120][12]u8 = undefined;
    var parent: [121]Property = undefined;
    const published = owned: {
        var root = try Resolver.initCompact(&.{}, a);
        defer root.deinitCompact(a);
        for (&names, 0..) |*name, i| {
            const property = try std.fmt.bufPrint(name, "--p{d}", .{i});
            try root.put(.{ .name = property, .raw = "5" }, 0);
        }
        try root.put(.{ .name = "--p119", .raw = "9" }, 10);
        try root.put(.{ .name = "--p119", .raw = "17" }, 8);
        try root.put(.{ .name = "--ink", .raw = "rgb(var(--p119),0,0)" }, 1);
        break :owned try root.finish(&parent, a);
    };
    defer a.free(published);
    // Child must inherit the parent's already computed rgb value, not
    // re-substitute its own override of the parent’s dependency.
    var child = try Resolver.initCompact(&parent, a);
    defer child.deinitCompact(a);
    try child.put(.{ .name = "--p119", .raw = "4" }, 10);
    try std.testing.expectEqualStrings("4", (try child.resolve("var(--p119)", 0, &tokens)).?);
    try std.testing.expectEqualStrings("rgb( 9 ,0,0)", (try child.resolve("var(--ink)", 0, &tokens)).?);
    try child.put(.{ .name = "--a", .raw = "var(--b)" }, 1);
    try child.put(.{ .name = "--b", .raw = "var(--a)" }, 1);
    try std.testing.expectEqualStrings("rgb( 9 ,0,0)", (try child.resolve("var(--a,var(--ink))", 0, &tokens)).?);
}

test "compact insertion limit and separate legacy insertion limit are exact" {
    const a = std.testing.allocator;
    var compact = try Resolver.initCompact(&.{}, a);
    defer compact.deinitCompact(a);
    var names: [max_compact_properties][12]u8 = undefined;
    var legacy = try Resolver.init(&.{});
    for (&names, 0..) |*name, i| {
        const property = try std.fmt.bufPrint(name, "--p{d}", .{i});
        try compact.put(.{ .name = property, .raw = "x" }, 0);
        if (i < max_properties) try legacy.put(.{ .name = property, .raw = "x" }, 0);
    }
    try std.testing.expectEqual(max_compact_properties, compact.len);
    try std.testing.expectError(error.VariableLimit, compact.put(.{ .name = "--plus-one", .raw = "x" }, 0));
    try std.testing.expectError(error.VariableLimit, legacy.put(.{ .name = "--plus-one", .raw = "x" }, 0));
    // Replacing existing entries is allowed even when the roster is full.
    try compact.put(.{ .name = "--p511", .raw = "late" }, 0);
    var tokens: [max_tokens]u8 = undefined;
    try std.testing.expectEqualStrings("late", (try compact.resolve("var(--p511)", 0, &tokens)).?);
}

test "compact allocation and finish fail without leaking or publishing scratch" {
    const a = std.testing.allocator;
    for (0..2) |site| {
        var failed = std.testing.FailingAllocator.init(a, .{ .fail_index = site });
        try std.testing.expectError(error.OutOfMemory, Resolver.initCompact(&.{}, failed.allocator()));
    }
    var resolver = try Resolver.initCompact(&.{}, a);
    defer resolver.deinitCompact(a);
    try resolver.put(.{ .name = "--seed", .raw = "9" }, 1);
    try resolver.put(.{ .name = "--color", .raw = "rgb(var(--seed),0,0)" }, 1);
    var failed = std.testing.FailingAllocator.init(a, .{ .fail_index = 0 });
    const initial = Property{ .name = "--sentinel", .value = "unchanged" };
    var published = [_]Property{ initial, initial };
    try std.testing.expectError(error.OutOfMemory, resolver.finish(&published, failed.allocator()));
    try std.testing.expectEqualDeep([_]Property{ initial, initial }, published);
    const published_storage = try resolver.finish(&published, a);
    defer a.free(published_storage);
    try std.testing.expectEqualStrings("rgb( 9 ,0,0)", published[1].value.?);
}

test "compact computed expansion storage bounds exact bytes before publishing overflow" {
    const a = std.testing.allocator;
    var resolver = try Resolver.initCompact(&.{}, a);
    defer resolver.deinitCompact(a);
    try resolver.put(.{ .name = "--seed", .raw = "0123456789abcdefx" }, 0);
    const raw = @as([1003]u8, @splat('x')) ++ " var(--seed)z";
    const per_value = 1024;
    const approved = max_compact_expanded_bytes / per_value;
    var names: [approved + 1][12]u8 = undefined;
    for (&names, 0..) |*name, i| {
        const property = try std.fmt.bufPrint(name, "--p{d}", .{i});
        try resolver.put(.{ .name = property, .raw = raw }, 0);
    }
    var scratch: [max_tokens]u8 = undefined;
    for (0..approved) |i| {
        var expression: [24]u8 = undefined;
        const ref_value = try std.fmt.bufPrint(&expression, "var(--p{d})", .{i});
        try std.testing.expectEqual(per_value, (try resolver.resolve(ref_value, 0, &scratch)).?.len);
    }
    try std.testing.expectEqual(max_compact_expanded_bytes, resolver.expanded_len);
    var expression: [24]u8 = undefined;
    const ref_value = try std.fmt.bufPrint(&expression, "var(--p{d})", .{approved});
    try std.testing.expectError(error.VariableLimit, resolver.resolve(ref_value, 0, &scratch));
    try std.testing.expectEqual(max_compact_expanded_bytes, resolver.expanded_len);
}

test "finish publishes null for a cycle even when raw tokens remain in scratch" {
    const a = std.testing.allocator;
    for ([_]bool{ false, true }) |compact| {
        var resolver = if (compact) try Resolver.initCompact(&.{}, a) else try Resolver.init(&.{});
        defer if (compact) resolver.deinitCompact(a);
        try resolver.put(.{ .name = "--a", .raw = "var(--a, red)" }, 1);
        try resolver.put(.{ .name = "--other", .raw = "var(--a, blue)" }, 1);
        var out: [2]Property = undefined;
        const storage = try resolver.finish(&out, a);
        defer if (storage.len != 0) a.free(storage);
        try std.testing.expectEqual(@as(?[]const u8, null), out[0].value);
        try std.testing.expectEqualStrings("blue", out[1].value.?);
    }
}

test "sparse universal registration defaults preserve reset inheritance and authored fallback" {
    const a = std.testing.allocator;
    const regs = [_]registered.Registration{
        .{ .name = "--absent", .syntax = .universal, .inherits = false, .initial = null },
        .{ .name = "--reset", .syntax = .universal, .inherits = false, .initial = null },
        .{ .name = "--follow", .syntax = .universal, .inherits = true, .initial = null },
        .{ .name = "--normal", .syntax = .length, .inherits = false, .initial = "2px" },
    };
    const parent = [_]Property{
        .{ .name = "--reset", .value = "red" },
        .{ .name = "--follow", .value = "green" },
    };
    var dense = try Resolver.initCompact(&parent, a);
    defer dense.deinitCompact(a);
    try dense.applyRegistrations(&regs);
    var sparse = try Resolver.initCompact(&parent, a);
    defer sparse.deinitCompact(a);
    try sparse.applyRegistrationsFor(&regs, true);
    try std.testing.expectEqual(@as(usize, 4), dense.len);
    try std.testing.expectEqual(@as(usize, 3), sparse.len);
    try std.testing.expect(sparse.find("--absent") == null);
    try std.testing.expect(sparse.find("--reset") != null);
    try std.testing.expect(sparse.registration("--absent") != null);
    var x: [max_tokens]u8 = undefined;
    var y: [max_tokens]u8 = undefined;
    for ([_][]const u8{ "var(--absent,purple)", "var(--reset,purple)", "var(--follow,purple)", "var(--normal,9px)" }) |ref_value| {
        try std.testing.expectEqualStrings((try dense.resolve(ref_value, 0, &x)).?, (try sparse.resolve(ref_value, 0, &y)).?);
    }
    try std.testing.expectEqualStrings("purple", (try sparse.resolve("var(--reset,purple)", 0, &x)).?);
    try sparse.put(.{ .name = "--reset", .raw = "inherit" }, 1);
    try sparse.put(.{ .name = "--absent", .raw = "blue" }, 1);
    try std.testing.expectEqualStrings("red", (try sparse.resolve("var(--reset,purple)", 0, &x)).?);
    try std.testing.expectEqualStrings("blue", (try sparse.resolve("var(--absent,purple)", 0, &x)).?);
    try sparse.put(.{ .name = "--absent", .raw = "initial" }, 2);
    try std.testing.expectEqualStrings("purple", (try sparse.resolve("var(--absent,purple)", 0, &x)).?);
}

test "sparse universal registration defaults reserve no slots but do not grow resolver cap" {
    const a = std.testing.allocator;
    var names: [max_compact_properties][12]u8 = undefined;
    var registrations: [48]registered.Registration = undefined;
    var missing: [48][12]u8 = undefined;
    for (&registrations, &missing, 0..) |*reg, *name, i| reg.* = .{
        .name = try std.fmt.bufPrint(name, "--empty{d}", .{i}),
        .syntax = .universal,
        .inherits = false,
        .initial = null,
    };
    var sparse = try Resolver.initCompact(&.{}, a);
    defer sparse.deinitCompact(a);
    try sparse.applyRegistrationsFor(&registrations, true);
    try std.testing.expectEqual(@as(usize, 0), sparse.len);
    for (&names, 0..) |*name, i| try sparse.put(.{ .name = try std.fmt.bufPrint(name, "--p{d}", .{i}), .raw = "5px" }, 1);
    try std.testing.expectEqual(max_compact_properties, sparse.len);
    try std.testing.expectError(error.VariableLimit, sparse.put(.{ .name = "--empty0", .raw = "7px" }, 1));
    var scratch: [max_tokens]u8 = undefined;
    try std.testing.expectEqualStrings("6px", (try sparse.resolve("var(--empty0,6px)", 0, &scratch)).?);
}
