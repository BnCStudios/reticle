//! A declaration block that scripts can read and change: what each longhand is set to, and the text
//! of the whole with as few shorthands as say it.

const std = @import("std");
const component = @import("component.zig");
const declarations = @import("../declarations.zig");
const grammar = @import("../properties/grammar.zig");
const logical = @import("../logical.zig");
const property_table = @import("../property_table.zig");
const shorthands = @import("shorthands.zig");
const specified = @import("specified.zig");
const tokenizer = @import("../tokenizer.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const Shorthand = shorthands.Shorthand;
const eql = std.mem.eql;

pub const Item = struct {
    /// A longhand, or a custom property.
    name: []const u8,
    value: []const u8,
    important: bool = false,
    /// The initial value that a shorthand set without saying it.
    implicit: bool = false,
    /// A shorthand that set this to something only known for an element. `value` is its whole value then.
    pending: []const u8 = "",

    fn isLonghand(self: Item) bool {
        return !std.mem.startsWith(u8, self.name, "--");
    }

    /// Empty for a part of a shorthand that is not known yet.
    pub fn text(self: Item) []const u8 {
        return if (self.pending.len > 0) "" else self.value;
    }
};

fn itemsOf(a: Allocator, name: []const u8, raw: []const u8, important: bool) Error!?[]Item {
    if (eql(u8, name, "--")) return null;
    const value = try specified.parse(a, name, raw) orelse return null;
    const shorthand: []const u8 = if (value.pending != null) property_table.find(name).?.name else "";
    const out = try a.alloc(Item, value.parts.len);
    for (out, value.parts) |*item, part| item.* = .{
        .name = part.name,
        .value = value.pending orelse part.value,
        .important = important,
        .implicit = part.implicit,
        .pending = shorthand,
    };
    return out;
}

/// Collects the declarations of a block. Of several for a property the last one counts, at its
/// place, unless only an earlier one is important.
pub const Builder = struct {
    a: Allocator,
    items: std.ArrayList(Item) = .empty,
    places: std.StringHashMapUnmanaged(usize) = .empty,
    removed: std.ArrayList(bool) = .empty,

    pub fn add(self: *Builder, declaration: []const Item) Error!void {
        for (declaration) |item| {
            const known = try self.places.getOrPut(self.a, item.name);
            if (known.found_existing) {
                if (self.items.items[known.value_ptr.*].important and !item.important) continue;
                self.removed.items[known.value_ptr.*] = true;
            }
            known.value_ptr.* = self.items.items.len;
            try self.items.append(self.a, item);
            try self.removed.append(self.a, false);
        }
    }

    /// What counts of all that was added. The next declaration begins a new block.
    pub fn finish(self: *Builder) []Item {
        const all = self.items.items;
        var len: usize = 0;
        for (all, self.removed.items) |item, gone| if (!gone) {
            all[len] = item;
            len += 1;
        };
        self.* = .{ .a = self.a };
        return all[0..len];
    }
};

/// What the text of a declaration block sets.
pub fn parse(a: Allocator, text: []const u8) Error![]Item {
    var builder: Builder = .{ .a = a };
    var rest = text;
    while (rest.len > 0) {
        const end = declarationEnd(rest);
        defer rest = rest[@min(end + 1, rest.len)..];
        try builder.add(try parseDeclaration(a, rest[0..end]) orelse continue);
    }
    return builder.finish();
}

/// `items` with all their text in memory of `a`, in two pieces.
pub fn copy(a: Allocator, items: []const Item) Error![]Item {
    var len: usize = 0;
    for (items) |item| len += item.name.len + item.value.len + item.pending.len;
    const out = try a.dupe(Item, items);
    errdefer a.free(out);
    var rest = try a.alloc(u8, len);
    for (out) |*item| inline for (.{ "name", "value", "pending" }) |field| {
        const text = @field(item, field);
        @memcpy(rest[0..text.len], text);
        @field(item, field) = rest[0..text.len];
        rest = rest[text.len..];
    };
    return out;
}

/// The place of the next `;` outside brackets, strings and comments.
pub fn declarationEnd(text: []const u8) usize {
    var tokens: tokenizer.Tokenizer = .{ .input = text, .max_tokens = std.math.maxInt(usize) };
    var depth: usize = 0;
    while (true) {
        const token = tokens.next() catch unreachable;
        switch (token.kind) {
            .eof => return text.len,
            .function, .lparen, .lbracket, .lbrace => depth += 1,
            .rparen, .rbracket, .rbrace => depth -|= 1,
            .semicolon => if (depth == 0) return token.start,
            else => {},
        }
    }
}

/// What one declaration sets, or null when it is not valid.
pub fn parseDeclaration(a: Allocator, text: []const u8) Error!?[]Item {
    var tokens: tokenizer.Tokenizer = .{ .input = text, .max_tokens = std.math.maxInt(usize) };
    var token = nextSolid(&tokens);
    if (token.kind != .ident) return null;
    const name = try component.unescape(a, token.text);
    token = nextSolid(&tokens);
    if (token.kind != .colon) return null;
    const value = text[token.end..];
    const plain = declarations.stripImportant(value);
    // A value of only `!important` is empty, which custom properties allow.
    return itemsOf(a, name, plain orelse value, plain != null);
}

fn nextSolid(tokens: *tokenizer.Tokenizer) tokenizer.Token {
    while (true) {
        const token = tokens.next() catch unreachable;
        if (token.kind != .whitespace and token.kind != .comment) return token;
    }
}

/// The block with the property set, or null when that changes nothing. Longhands that are there
/// keep their places.
pub fn set(a: Allocator, items: []const Item, name: []const u8, value: []const u8, important: bool) Error!?[]Item {
    const new = try itemsOf(a, name, value, important) orelse return null;
    var out: std.ArrayList(Item) = .empty;
    try out.ensureTotalCapacity(a, items.len + new.len);
    out.appendSliceAssumeCapacity(items);
    var changed = false;
    for (new) |item| {
        const at = for (out.items, 0..) |other, i| {
            if (eql(u8, other.name, item.name)) break i;
        } else out.items.len;
        // In its place it would give way to what comes after it.
        if (at == out.items.len or crosses(out.items[at + 1 ..], item.name)) {
            if (at < out.items.len) _ = out.orderedRemove(at);
            out.appendAssumeCapacity(item);
            changed = true;
            continue;
        }
        const known = &out.items[at];
        const same = eql(u8, known.value, item.value) and known.important == item.important and
            known.implicit == item.implicit and eql(u8, known.pending, item.pending);
        changed = changed or !same;
        known.* = item;
    }
    return if (changed) out.items else null;
}

/// Whether one of `items` names a side like `name` does, but in the other way.
fn crosses(items: []const Item, name: []const u8) bool {
    const own = logical.Group.of(name) orelse return false;
    for (items) |item| {
        if (logical.Group.of(item.name)) |group| if (group.crosses(own)) return true;
    }
    return false;
}

/// The names of the longhands that `name` stands for.
fn longhandsOf(name: []const u8, one: *[1][]const u8) []const []const u8 {
    one[0] = name;
    if (std.mem.startsWith(u8, name, "--")) return one;
    const property = property_table.find(name) orelse return &.{};
    if (shorthands.find(property.name)) |shorthand| return shorthand.longhands;
    one[0] = property.name;
    return one;
}

/// The block without the property, or null when it is not there.
pub fn remove(a: Allocator, items: []const Item, name: []const u8) Error!?[]Item {
    var one: [1][]const u8 = undefined;
    const names = longhandsOf(name, &one);
    var out: std.ArrayList(Item) = .empty;
    try out.ensureTotalCapacity(a, items.len);
    for (items) |item| {
        for (names) |other| {
            if (eql(u8, other, item.name)) break;
        } else out.appendAssumeCapacity(item);
    }
    return if (out.items.len == items.len) null else out.items;
}

/// The value of a property. Empty when the block does not have it, or has no single value for it.
pub fn get(a: Allocator, items: []const Item, name: []const u8) Error![]const u8 {
    if (property_table.find(name)) |property| if (shorthands.find(property.name)) |shorthand| {
        var parts: [shorthands.max_longhands]?Item = undefined;
        @memset(parts[0..shorthand.longhands.len], null);
        for (items) |item| for (shorthand.longhands, 0..) |longhand, i| {
            if (eql(u8, longhand, item.name)) parts[i] = item;
        };
        return try shorthandText(a, shorthand, parts[0..shorthand.longhands.len]) orelse "";
    };
    return if (find(items, name)) |item| item.text() else "";
}

pub fn isImportant(items: []const Item, name: []const u8) bool {
    var one: [1][]const u8 = undefined;
    const names = longhandsOf(name, &one);
    for (names) |other| {
        const item = find(items, other) orelse return false;
        if (!item.important) return false;
    }
    return names.len > 0;
}

fn find(items: []const Item, name: []const u8) ?Item {
    const property: ?*const property_table.Property = if (std.mem.startsWith(u8, name, "--")) null else property_table.find(name) orelse return null;
    const canonical = if (property) |p| p.name else name;
    for (items) |item| if (eql(u8, item.name, canonical)) return item;
    return null;
}

/// The value of a shorthand from its longhands. Null when one is missing or they have different
/// importance, and when the shorthand cannot say them.
fn shorthandText(a: Allocator, shorthand: *const Shorthand, items: []const ?Item) Error!?[]const u8 {
    const first = items[0] orelse return null;
    var parts: [shorthands.max_longhands]shorthands.Part = undefined;
    var all_wide = true;
    var some_wide = false;
    for (items, parts[0..items.len]) |maybe, *part| {
        const item = maybe orelse return null;
        if (item.important != first.important or !eql(u8, item.pending, first.pending)) return null;
        if (item.pending.len > 0 and (!eql(u8, item.pending, shorthand.name) or !eql(u8, item.value, first.value))) return null;
        const wide = !item.implicit and grammar.isCssWideKeyword(item.value);
        some_wide = some_wide or wide;
        all_wide = all_wide and wide and eql(u8, item.value, first.value);
        part.* = .{ .name = item.name, .value = item.value, .implicit = item.implicit };
    }
    if (first.pending.len > 0 or all_wide) return first.value;
    if (some_wide or anyPending(parts[0..items.len])) return null;
    return shorthands.join(a, shorthand, parts[0..items.len]);
}

/// Whether a longhand has a value of its own that is not known yet.
fn anyPending(parts: []const shorthands.Part) bool {
    for (parts) |part| {
        for ([_][]const u8{ "var(", "env(", "attr(" }) |call| {
            if (std.ascii.findIgnoreCase(part.value, call) != null) return true;
        }
    }
    return false;
}

/// The block as text.
pub fn serialize(a: Allocator, items: []const Item) Error![]const u8 {
    return write(a, items, false);
}

/// Like `serialize`, but text that sets the same when it is parsed. A shorthand of which only some
/// longhands are left, and whose value is not known yet, has no such text otherwise. And Chrome
/// says a shorthand in the place of its first longhand, whatever stands between them.
pub fn effective(a: Allocator, items: []const Item) Error![]const u8 {
    return write(a, items, true);
}

/// Whether `effective` differs from `serialize`.
pub fn needsEffective(a: Allocator, items: []const Item) Error!bool {
    for (items) |item| {
        const group = logical.Group.of(item.name) orelse continue;
        if (group.is_logical) return !eql(u8, try serialize(a, items), try effective(a, items));
    }
    var whole: []const u8 = "";
    for (items) |item| {
        if (item.pending.len == 0 or eql(u8, item.pending, whole)) continue;
        whole = item.pending;
        if ((try get(a, items, whole)).len == 0) return true;
    }
    return false;
}

fn write(a: Allocator, items: []const Item, reparsable: bool) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    if (reparsable) try writeBroken(a, &out, items);
    var places: std.StringHashMapUnmanaged(usize) = .empty;
    try places.ensureTotalCapacity(a, std.math.cast(u32, items.len) orelse return error.OutOfMemory);
    for (items, 0..) |item, i| if (item.isLonghand()) places.putAssumeCapacity(item.name, i);
    const done = try a.alloc(bool, items.len);
    @memset(done, false);
    // Nothing that is not in `all` changes what is.
    var all_text = try allText(a, items, &places);
    for (items, 0..) |item, i| {
        if (done[i]) continue;
        if (all_text) |text| if (isOfAll(item.name)) {
            try writeOne(a, &out, shorthands.whole.name, text, item.important);
            for (shorthands.whole.longhands) |name| done[places.get(name).?] = true;
            all_text = null;
            continue;
        };
        const known = if (item.isLonghand()) shorthands.of(item.name) else &.{};
        for (known) |shorthand| {
            var parts: [19]?Item = @splat(null);
            for (shorthand.longhands, parts[0..shorthand.longhands.len]) |name, *part| {
                const at = places.get(name) orelse break;
                if (done[at]) break;
                part.* = items[at];
            }
            const text = try shorthandText(a, shorthand, parts[0..shorthand.longhands.len]) orelse continue;
            if (reparsable and isDivided(items, &places, shorthand.longhands)) continue;
            try writeOne(a, &out, shorthand.name, text, item.important);
            for (shorthand.longhands) |name| done[places.get(name).?] = true;
            break;
        } else {
            if (!(reparsable and item.pending.len > 0)) try writeOne(a, &out, item.name, item.text(), item.important);
            done[i] = true;
        }
    }
    return out.items;
}

/// The value of `all` when the block has one for every longhand of it.
fn allText(a: Allocator, items: []const Item, places: *const std.StringHashMapUnmanaged(usize)) Error!?[]const u8 {
    const longhands = shorthands.whole.longhands;
    if (places.count() < longhands.len) return null;
    var parts: [longhands.len]?Item = undefined;
    for (longhands, &parts) |name, *part| part.* = items[places.get(name) orelse return null];
    return shorthandText(a, &shorthands.whole, &parts);
}

fn isOfAll(name: []const u8) bool {
    for (shorthands.whole.longhands) |longhand| if (eql(u8, longhand, name)) return true;
    return false;
}

/// Whether something between the longhands counts more than the first of them, and less than the last.
fn isDivided(items: []const Item, places: *const std.StringHashMapUnmanaged(usize), longhands: []const []const u8) bool {
    var first = items.len;
    var last: usize = 0;
    for (longhands) |name| {
        const at = places.get(name).?;
        first = @min(first, at);
        last = @max(last, at);
    }
    // They stand together most of the time.
    if (last - first + 1 == longhands.len) return false;
    for (longhands) |name| if (crosses(items[first..last], name)) return true;
    return false;
}

/// The shorthands that are only there in part, each with `revert-layer` for what is gone. What the
/// block sets otherwise comes after them.
fn writeBroken(a: Allocator, out: *std.ArrayList(u8), items: []const Item) Error!void {
    var written: [shorthands.all.len]bool = @splat(false);
    for (items) |item| {
        if (item.pending.len == 0) continue;
        const shorthand = shorthands.find(item.pending).?;
        const index = (@intFromPtr(shorthand) - @intFromPtr(&shorthands.all)) / @sizeOf(Shorthand);
        if (written[index]) continue;
        written[index] = true;
        if ((try get(a, items, shorthand.name)).len > 0) continue;
        try writeOne(a, out, shorthand.name, item.value, item.important);
        for (shorthand.longhands) |name| if (find(items, name) == null) try writeOne(a, out, name, "revert-layer", item.important);
    }
}

fn writeOne(a: Allocator, out: *std.ArrayList(u8), name: []const u8, value: []const u8, important: bool) Error!void {
    if (out.items.len > 0) try out.append(a, ' ');
    if (std.mem.startsWith(u8, name, "--")) {
        try component.appendIdent(a, out, name);
    } else try out.appendSlice(a, name);
    try out.print(a, ": {s}{s};", .{ value, if (important) " !important" else "" });
}
