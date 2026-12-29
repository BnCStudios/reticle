//! Tells selectors that are valid, but that this engine cannot match yet, from those that are wrong.

const std = @import("std");
const members = @import("members.zig");

const Call = members.Call;

const Use = enum {
    /// A pseudo-class without arguments.
    plain,
    /// One whose argument is a name.
    name,
    /// One whose argument is a compound selector.
    compound,
    /// The same, but the argument can be left out.
    maybe_compound,
    /// A pseudo-element.
    element,
    /// One that older pages write with a single colon.
    old_element,
    /// One whose arguments are names.
    names_element,
    compound_element,
    maybe_compound_element,

    fn isElement(self: Use) bool {
        return @backingInt(self) >= @backingInt(Use.element);
    }
};

const known = std.StaticStringMap(Use).initComptime(.{
    .{ "active", .plain },               .{ "after", .old_element },
    .{ "any-link", .plain },             .{ "autofill", .plain },
    .{ "backdrop", .element },           .{ "before", .old_element },
    .{ "cue", .maybe_compound_element }, .{ "default", .plain },
    .{ "defined", .plain },              .{ "dir", .name },
    .{ "empty", .plain },                .{ "enabled", .plain },
    .{ "first-letter", .old_element },   .{ "first-line", .old_element },
    .{ "focus-visible", .plain },        .{ "focus-within", .plain },
    .{ "fullscreen", .plain },           .{ "host", .maybe_compound },
    .{ "host-context", .compound },      .{ "in-range", .plain },
    .{ "indeterminate", .plain },        .{ "invalid", .plain },
    .{ "lang", .name },                  .{ "link", .plain },
    .{ "marker", .element },             .{ "modal", .plain },
    .{ "open", .plain },                 .{ "optional", .plain },
    .{ "out-of-range", .plain },         .{ "part", .names_element },
    .{ "placeholder", .element },        .{ "placeholder-shown", .plain },
    .{ "popover-open", .plain },         .{ "read-only", .plain },
    .{ "read-write", .plain },           .{ "required", .plain },
    .{ "selection", .element },          .{ "slotted", .compound_element },
    .{ "target", .plain },               .{ "user-invalid", .plain },
    .{ "user-valid", .plain },           .{ "valid", .plain },
    .{ "visited", .plain },
});

/// Whether a selector that the engine does not understand is right all the same.
pub fn isValid(it: *Call, selector: []const u8) !bool {
    // An argument is looked at once for each level it is in.
    const levels = @as(usize, it.dom().limits.max_not_depth) + 1;
    try it.vm.chargeText(selector.len *| levels);
    var plainer: Plainer = .{ .allocator = it.bridge.allocator, .rest = selector, .max_depth = levels };
    defer plainer.out.deinit(plainer.allocator);
    try plainer.run();
    return it.dom().isValidSelector(it.bridge.allocator, plainer.out.items);
}

/// Those of the selectors in a valid list that the engine can match, as a list that the caller frees.
/// Null if there are none.
pub fn knownPart(it: *Call, list: []const u8) !?[]const u8 {
    const allocator = it.bridge.allocator;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var start: usize = 0;
    while (start < list.len) {
        const end = start + selectorLength(list[start..]);
        if (try it.dom().isValidSelector(allocator, list[start..end])) {
            if (out.items.len > 0) try out.append(allocator, ',');
            try out.appendSlice(allocator, list[start..end]);
        }
        start = end + 1;
    }
    return if (out.items.len > 0) try out.toOwnedSlice(allocator) else null;
}

/// Where the first selector of a list ends.
fn selectorLength(list: []const u8) usize {
    var i: usize = 0;
    while (i < list.len) switch (list[i]) {
        ',' => return i,
        '/' => i = if (std.mem.startsWith(u8, list[i..], "/*")) (std.mem.indexOfPos(u8, list, i + 2, "*/") orelse return list.len) + 2 else i + 1,
        else => i += stepLength(list[i..]),
    };
    return list.len;
}

/// Something that no selector can have.
const wrong = "!";
/// Stands for what the engine does not know.
const stand_in = ":hover";

/// Writes the selector with what the engine does not know replaced: it is as valid as before.
const Plainer = struct {
    allocator: std.mem.Allocator,
    rest: []const u8,
    max_depth: usize,
    out: std.ArrayList(u8) = .empty,
    depth: usize = 0,
    /// The pseudo-element whose argument is being written.
    open_element: ?Use = null,

    fn run(self: *Plainer) !void {
        while (self.rest.len > 0) {
            const c = self.rest[0];
            switch (c) {
                '\\' => {
                    self.rest = self.rest[escapeLength(self.rest)..];
                    try self.put("a");
                },
                '"', '\'' => try self.copy(stringLength(self.rest)),
                '/' => if (std.mem.startsWith(u8, self.rest, "/*")) self.skipComment() else try self.copy(1),
                '[' => try self.attribute(),
                '|', '*' => {
                    const bar: usize = if (c == '|') 0 else 1;
                    const starts = self.out.items.len == 0 or std.mem.indexOfScalar(u8, " \t\n\r\x0c>+~,(", self.out.items[self.out.items.len - 1]) != null;
                    if (starts and bar + 1 < self.rest.len and self.rest[bar] == '|' and (isNamePart(self.rest[bar + 1]) or self.rest[bar + 1] == '*')) {
                        self.rest = self.rest[bar + 1 ..];
                    }
                    if (self.rest[0] == '*' or c == '|') try self.copy(1);
                },
                ':' => try self.pseudo(),
                else => {
                    // A name does not start with a digit.
                    if ((c == '.' or c == '#') and !startsName(self.rest[1..])) try self.put(wrong);
                    if (c == '(') self.depth += 1;
                    if (c == ')') self.depth -|= 1;
                    try self.copy(1);
                    if (c == ')' and self.depth == 0) if (self.open_element) |use| {
                        self.open_element = null;
                        try self.afterElement(use);
                    };
                },
            }
        }
    }

    fn put(self: *Plainer, text: []const u8) !void {
        try self.out.appendSlice(self.allocator, text);
    }

    fn copy(self: *Plainer, len: usize) !void {
        try self.put(self.rest[0..len]);
        self.rest = self.rest[len..];
    }

    fn skipComment(self: *Plainer) void {
        const end = std.mem.indexOfPos(u8, self.rest, 2, "*/");
        self.rest = if (end) |i| self.rest[i + 2 ..] else "";
    }

    fn attribute(self: *Plainer) !void {
        try self.copy(1);
        while (self.rest.len > 0 and std.ascii.isWhitespace(self.rest[0])) self.rest = self.rest[1..];
        for ([_][]const u8{ "*|", "|" }) |any| if (std.mem.startsWith(u8, self.rest, any)) {
            if (self.rest.len > any.len and isNamePart(self.rest[any.len])) self.rest = self.rest[any.len..];
            break;
        };
        while (self.rest.len > 0) switch (self.rest[0]) {
            ']' => return self.copy(1),
            '"', '\'' => try self.copy(stringLength(self.rest)),
            '\\' => {
                self.rest = self.rest[escapeLength(self.rest)..];
                try self.put("a");
            },
            else => try self.copy(1),
        };
    }

    fn pseudo(self: *Plainer) !void {
        const colons: usize = if (std.mem.startsWith(u8, self.rest, "::")) 2 else 1;
        var end = colons;
        while (end < self.rest.len and isNamePart(self.rest[end])) end += 1;
        var buf: [32]u8 = undefined;
        const name = self.rest[colons..end];
        const use = (if (name.len <= buf.len) known.get(std.ascii.lowerString(&buf, name)) else null) orelse return self.copy(end);

        if (use.isElement() != (colons == 2) and use != .old_element) return self.fail(end);
        // `:not(::before)` is wrong.
        if (use.isElement() and self.depth > 0) return self.fail(end);
        self.rest = self.rest[end..];

        const has_arguments = self.rest.len > 0 and self.rest[0] == '(';
        switch (use) {
            .plain, .element, .old_element => if (has_arguments) return self.fail(0),
            .name, .names_element, .compound, .compound_element => if (!has_arguments) return self.fail(0),
            .maybe_compound, .maybe_compound_element => {},
        }
        try self.put(stand_in);
        if (has_arguments) switch (use) {
            .name, .names_element => {
                const len = argumentLength(self.rest);
                const count = countNames(self.rest[1..len]) orelse 0;
                if (count == 0 or (count > 1 and use == .name)) return self.fail(len);
                self.rest = self.rest[@min(len + 1, self.rest.len)..];
            },
            else => {
                if (self.depth >= self.max_depth or !isCompound(self.rest[1..argumentLength(self.rest)])) return self.fail(0);
                try self.put(":not");
                self.depth += 1;
                try self.copy(1);
                if (use.isElement()) self.open_element = use;
                return;
            },
        };
        if (use.isElement()) try self.afterElement(use);
    }

    /// Nothing can follow a pseudo-element but, for some, another one or a pseudo-class.
    fn afterElement(self: *Plainer, use: Use) !void {
        while (std.mem.startsWith(u8, self.rest, "/*")) self.skipComment();
        if (use == .compound_element and std.mem.startsWith(u8, self.rest, "::")) return;
        if (use == .names_element and std.mem.startsWith(u8, self.rest, ":")) return;
        while (self.rest.len > 0 and std.ascii.isWhitespace(self.rest[0])) self.rest = self.rest[1..];
        if (self.rest.len > 0 and self.rest[0] != ',') try self.put(wrong);
    }

    fn fail(self: *Plainer, len: usize) !void {
        self.rest = self.rest[len..];
        try self.put(wrong);
    }
};

fn isNamePart(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c >= 0x80;
}

/// Whether a name can start like this. A digit does not start one.
fn startsName(text: []const u8) bool {
    if (text.len == 0) return false;
    const rest = if (text[0] == '-') text[1..] else text;
    if (rest.len == 0) return false;
    return rest[0] == '\\' or (isNamePart(rest[0]) and !std.ascii.isDigit(rest[0]));
}

fn escapeLength(text: []const u8) usize {
    var end: usize = 1;
    while (end < @min(text.len, 7) and std.ascii.isHex(text[end])) end += 1;
    if (end == 1) return @min(text.len, 2);
    return if (end < text.len and std.ascii.isWhitespace(text[end])) end + 1 else end;
}

/// Of a text in quotes, with them.
fn stringLength(text: []const u8) usize {
    var i: usize = 1;
    while (i < text.len) : (i += 1) {
        if (text[i] == '\\') i += 1 else if (text[i] == text[0]) return i + 1;
    }
    return text.len;
}

/// Where the parenthesis that opens `text` is closed, or its length.
fn argumentLength(text: []const u8) usize {
    var depth: usize = 0;
    var i: usize = 0;
    while (i < text.len) switch (text[i]) {
        '"', '\'' => i += stringLength(text[i..]),
        '\\' => i += escapeLength(text[i..]),
        else => |c| {
            if (c == '(') depth += 1;
            if (c == ')') depth -|= 1;
            if (depth == 0) return i;
            i += 1;
        },
    };
    return text.len;
}

/// How many names there are, or null if there is something else.
fn countNames(text: []const u8) ?usize {
    var count: usize = 0;
    var in_name = false;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        const is_name = c == '\\' or isNamePart(c);
        if (!is_name and !std.ascii.isWhitespace(c)) return null;
        if (is_name and !in_name) {
            if (!startsName(text[i..])) return null;
            count += 1;
        }
        in_name = is_name;
        i += if (c == '\\') escapeLength(text[i..]) else 1;
    }
    return count;
}

/// Whether there is only one element in this argument.
fn isCompound(argument: []const u8) bool {
    const text = std.mem.trim(u8, argument, " \t\n\r\x0c");
    var i: usize = 0;
    while (i < text.len) switch (text[i]) {
        ' ', '\t', '\n', '\r', '\x0c', '>', '+', '~', ',' => return false,
        else => i += stepLength(text[i..]),
    };
    return true;
}

/// Of the character that `text` starts with, or of all that it encloses.
fn stepLength(text: []const u8) usize {
    return switch (text[0]) {
        '"', '\'' => stringLength(text),
        '\\' => escapeLength(text),
        '(' => @min(argumentLength(text) + 1, text.len),
        '[' => {
            var i: usize = 1;
            while (i < text.len and text[i] != ']') i += if (text[i] == '"' or text[i] == '\'') stringLength(text[i..]) else 1;
            return @min(i + 1, text.len);
        },
        else => 1,
    };
}
