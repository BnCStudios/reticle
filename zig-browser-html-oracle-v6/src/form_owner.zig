//! Static form-owner projection. It grants no DOM or submission capability.
const std = @import("std");

pub const Origin = enum { parser_pointer, explicit_id, ancestor };
pub const Link = struct { control: u16, form: ?u16, origin: ?Origin };

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

pub fn isControl(name: []const u8) bool {
    const controls = [_][]const u8{ "button", "fieldset", "input", "object", "output", "select", "textarea" };
    for (controls) |control| if (eq(name, control)) return true;
    return false;
}

fn html(row: anytype) bool {
    return eq(row.namespace orelse "", "http://www.w3.org/1999/xhtml");
}

fn attr(row: anytype, name: []const u8) ?[]const u8 {
    for (row.attributes) |a| {
        if (a.namespace == null and eq(a.name, name)) return a.value;
    }
    return null;
}

const Scope = struct { connected: bool, nearest_form: ?u16 };

/// Template contents appear under their owner in the preorder projection,
/// but are a separate disconnected DOM tree. Hints are same-parse indexes.
pub fn derive(a: std.mem.Allocator, rows: anytype, hints: []const ?u16, connected: bool) ![]Link {
    std.debug.assert(rows.len == hints.len);
    var ids: std.StringHashMapUnmanaged(u16) = .empty;
    defer ids.deinit(a);
    const scope = try a.alloc(Scope, rows.len);
    defer a.free(scope);
    for (rows, 0..) |row, i| {
        scope[i] = if (row.parent) |parent| blk: {
            const owner = rows[parent];
            if (html(owner) and eq(owner.value, "template"))
                break :blk .{ .connected = false, .nearest_form = null };
            break :blk .{
                .connected = scope[parent].connected,
                .nearest_form = if (html(owner) and eq(owner.value, "form")) parent else scope[parent].nearest_form,
            };
        } else .{ .connected = connected, .nearest_form = null };
        if (!scope[i].connected or row.kind != .element) continue;
        if (attr(row, "id")) |value| {
            if (value.len == 0) continue;
            const entry = try ids.getOrPut(a, value);
            if (!entry.found_existing) entry.value_ptr.* = @intCast(i);
        }
    }
    var links: std.ArrayList(Link) = .empty;
    errdefer links.deinit(a);
    for (rows, 0..) |row, i| {
        if (row.kind != .element or !html(row) or !isControl(row.value)) continue;
        var link: Link = .{ .control = @intCast(i), .form = null, .origin = null };
        const explicit = if (scope[i].connected) attr(row, "form") else null;
        if (explicit) |name| {
            if (ids.get(name)) |target| {
                if (html(rows[target]) and eq(rows[target].value, "form")) {
                    link.form = target;
                    link.origin = .explicit_id;
                }
            }
        } else {
            if (scope[i].connected and hints[i] != null) {
                const target = hints[i].?;
                if (scope[target].connected and html(rows[target]) and eq(rows[target].value, "form")) {
                    link.form = target;
                    link.origin = .parser_pointer;
                }
            }
            if (link.form == null) {
                if (scope[i].nearest_form) |target| {
                    link.form = target;
                    link.origin = .ancestor;
                }
            }
        }
        try links.append(a, link);
    }
    return links.toOwnedSlice(a);
}
