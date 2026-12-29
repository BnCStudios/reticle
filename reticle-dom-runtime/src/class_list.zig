const std = @import("std");
const dom = @import("dom.zig");
const node_mod = @import("node.zig");

const Dom = dom.Dom;
const NodeId = node_mod.NodeId;
const DomError = node_mod.DomError;

pub const ClassList = struct {
    dom: *Dom,
    node_id: NodeId,

    pub fn contains(self: ClassList, class_name: []const u8) bool {
        return self.dom.classListContains(self.node_id, class_name);
    }

    pub fn add(self: ClassList, class_name: []const u8) DomError!bool {
        return self.dom.classListAdd(self.node_id, class_name);
    }

    pub fn remove(self: ClassList, class_name: []const u8) DomError!bool {
        return self.dom.classListRemove(self.node_id, class_name);
    }

    pub fn toggle(self: ClassList, class_name: []const u8) DomError!bool {
        return self.dom.classListToggle(self.node_id, class_name);
    }

    pub fn toggleForce(self: ClassList, class_name: []const u8, force: ?bool) DomError!bool {
        return self.dom.classListToggleForce(self.node_id, class_name, force);
    }

    pub fn replace(self: ClassList, old_token: []const u8, new_token: []const u8) DomError!bool {
        return self.dom.classListReplace(self.node_id, old_token, new_token);
    }

    pub fn length(self: ClassList) usize {
        return self.dom.classListLength(self.node_id);
    }

    pub fn item(self: ClassList, index: usize) ?[]const u8 {
        return self.dom.classListItem(self.node_id, index);
    }

    pub fn value(self: ClassList) []const u8 {
        return self.dom.getAttribute(self.node_id, "class") orelse "";
    }

    pub fn setValue(self: ClassList, raw: []const u8) DomError!void {
        try self.dom.setAttribute(self.node_id, "class", raw);
    }

    pub fn addMany(self: ClassList, tokens: []const []const u8) DomError!void {
        for (tokens) |tok| try validateClassToken(tok);
        for (tokens) |tok| _ = try self.dom.classListAdd(self.node_id, tok);
    }

    pub fn removeMany(self: ClassList, tokens: []const []const u8) DomError!void {
        for (tokens) |tok| try validateClassToken(tok);
        for (tokens) |tok| _ = try self.dom.classListRemove(self.node_id, tok);
    }
};

pub const DOMTokenList = ClassList;

fn validateClassToken(token: []const u8) DomError!void {
    if (token.len == 0) return error.SyntaxError;
    for (token) |c| {
        if (c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == '\x0c') {
            return error.InvalidCharacterError;
        }
    }
}

pub fn classListContains(self: *const Dom, id: NodeId, class_name: []const u8) bool {
    if (class_name.len == 0) return false;
    const raw = self.getAttribute(id, "class") orelse return false;
    var it = std.mem.tokenizeAny(u8, raw, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, class_name)) return true;
    }
    return false;
}

pub fn classListLength(self: *const Dom, id: NodeId) usize {
    const cls = self.getAttribute(id, "class") orelse return 0;
    var count: usize = 0;
    var it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
    while (it.next()) |tok| {
        var dup = false;
        var prev_it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
        while (prev_it.next()) |prev| {
            if (prev.ptr == tok.ptr) break;
            if (std.mem.eql(u8, prev, tok)) {
                dup = true;
                break;
            }
        }
        if (!dup) count += 1;
    }
    return count;
}

pub fn classListItem(self: *const Dom, id: NodeId, index: usize) ?[]const u8 {
    const cls = self.getAttribute(id, "class") orelse return null;
    var cur_idx: usize = 0;
    var it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
    while (it.next()) |tok| {
        var dup = false;
        var prev_it = std.mem.tokenizeAny(u8, cls, " \t\r\n\x0c");
        while (prev_it.next()) |prev| {
            if (prev.ptr == tok.ptr) break;
            if (std.mem.eql(u8, prev, tok)) {
                dup = true;
                break;
            }
        }
        if (!dup) {
            if (cur_idx == index) return tok;
            cur_idx += 1;
        }
    }
    return null;
}

pub fn classListAdd(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
    try validateClassToken(class_name);
    if (self.classListContains(id, class_name)) return false;
    const cur = self.getAttribute(id, "class") orelse "";
    const trimmed = std.mem.trim(u8, cur, " \t\n\r\x0c");
    if (trimmed.len == 0) {
        try self.setAttribute(id, "class", class_name);
    } else {
        const joined = try std.fmt.allocPrint(self.allocator, "{s} {s}", .{ trimmed, class_name });
        defer self.allocator.free(joined);
        try self.setAttribute(id, "class", joined);
    }
    return true;
}

pub fn classListRemove(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
    try validateClassToken(class_name);
    const cur = self.getAttribute(id, "class") orelse return false;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(self.allocator);

    var removed = false;
    var it = std.mem.tokenizeAny(u8, cur, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, class_name)) {
            removed = true;
            continue;
        }
        if (out.items.len > 0) try out.append(self.allocator, ' ');
        try out.appendSlice(self.allocator, tok);
    }
    if (!removed) return false;
    try self.setAttribute(id, "class", out.items);
    return true;
}

pub fn classListToggle(self: *Dom, id: NodeId, class_name: []const u8) DomError!bool {
    return self.classListToggleForce(id, class_name, null);
}

pub fn classListToggleForce(self: *Dom, id: NodeId, class_name: []const u8, force: ?bool) DomError!bool {
    try validateClassToken(class_name);
    const present = self.classListContains(id, class_name);
    if (force) |f| {
        if (f) {
            if (!present) _ = try self.classListAdd(id, class_name);
            return true;
        } else {
            if (present) _ = try self.classListRemove(id, class_name);
            return false;
        }
    }
    if (present) {
        _ = try self.classListRemove(id, class_name);
        return false;
    }
    _ = try self.classListAdd(id, class_name);
    return true;
}

pub fn classListReplace(self: *Dom, id: NodeId, old_token: []const u8, new_token: []const u8) DomError!bool {
    try validateClassToken(old_token);
    try validateClassToken(new_token);
    const cur = self.getAttribute(id, "class") orelse return false;

    var tokens: std.ArrayList([]const u8) = .empty;
    defer tokens.deinit(self.allocator);

    var found = false;
    var it = std.mem.tokenizeAny(u8, cur, " \t\n\r\x0c");
    while (it.next()) |tok| {
        if (std.mem.eql(u8, tok, old_token)) {
            found = true;
            var already = false;
            for (tokens.items) |ex| {
                if (std.mem.eql(u8, ex, new_token)) {
                    already = true;
                    break;
                }
            }
            if (!already) try tokens.append(self.allocator, new_token);
        } else {
            var already = false;
            for (tokens.items) |ex| {
                if (std.mem.eql(u8, ex, tok)) {
                    already = true;
                    break;
                }
            }
            if (!already) try tokens.append(self.allocator, tok);
        }
    }
    if (!found) return false;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(self.allocator);
    for (tokens.items, 0..) |tok, idx| {
        if (idx > 0) try out.append(self.allocator, ' ');
        try out.appendSlice(self.allocator, tok);
    }
    try self.setAttribute(id, "class", out.items);
    return true;
}
