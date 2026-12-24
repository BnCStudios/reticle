const std = @import("std");
const cascade = @import("cascade.zig");

const StyleSheetSource = cascade.StyleSheetSource;
const Origin = cascade.Origin;

const LayerNode = struct {
    name: []const u8,
    sheet_scope: ?usize,
    children: std.ArrayList(u32) = .empty,
    rank: u32 = 0,
};

pub const LayerTable = struct {
    nodes: std.ArrayList(LayerNode) = .empty,

    pub fn build(
        aa: std.mem.Allocator,
        sheets: []const StyleSheetSource,
        origin: Origin,
        max_layers: usize,
    ) !LayerTable {
        var tbl = LayerTable{};
        // Node 0 is the virtual root.
        try tbl.nodes.append(aa, .{ .name = "", .sheet_scope = null });

        for (sheets, 0..) |src, sheet_idx| {
            if (src.origin != origin or !src.sheet.has_layers) continue;
            for (src.sheet.layer_declarations) |path| {
                try tbl.registerPath(aa, sheet_idx, path, max_layers);
            }
            for (src.sheet.rules) |rule| {
                if (rule.layer_path.len > 0) {
                    try tbl.registerPath(aa, sheet_idx, rule.layer_path, max_layers);
                }
            }
        }

        // Assign post-order DFS ranks: sublayers rank BEFORE their parent layer,
        // and earlier sibling layers rank BEFORE later sibling layers.
        var next_rank: u32 = 0;
        tbl.assignPostOrder(0, &next_rank, 0);
        return tbl;
    }

    fn registerPath(
        self: *LayerTable,
        aa: std.mem.Allocator,
        sheet_idx: usize,
        path: []const []const u8,
        max_layers: usize,
    ) !void {
        var cur: u32 = 0;
        for (path) |seg| {
            const scope: ?usize = if (std.mem.startsWith(u8, seg, "__anon_")) sheet_idx else null;
            if (self.findChild(cur, seg, scope)) |child_idx| {
                cur = child_idx;
            } else {
                if (self.nodes.items.len > max_layers) return;
                const new_idx: u32 = @intCast(self.nodes.items.len);
                try self.nodes.append(aa, .{ .name = seg, .sheet_scope = scope });
                try self.nodes.items[cur].children.append(aa, new_idx);
                cur = new_idx;
            }
        }
    }

    fn findChild(self: *const LayerTable, parent_idx: u32, name: []const u8, scope: ?usize) ?u32 {
        for (self.nodes.items[parent_idx].children.items) |child_idx| {
            const node = self.nodes.items[child_idx];
            if (node.sheet_scope == scope and std.mem.eql(u8, node.name, name)) {
                return child_idx;
            }
        }
        return null;
    }

    fn assignPostOrder(self: *LayerTable, node_idx: u32, next_rank: *u32, depth: u8) void {
        if (depth >= 32) return;
        for (self.nodes.items[node_idx].children.items) |child_idx| {
            self.assignPostOrder(child_idx, next_rank, depth + 1);
        }
        if (node_idx != 0) {
            self.nodes.items[node_idx].rank = next_rank.*;
            next_rank.* += 1;
        }
    }

    pub fn rankOf(self: *const LayerTable, sheet_idx: usize, path: []const []const u8) ?u32 {
        if (path.len == 0) return null;
        var cur: u32 = 0;
        for (path) |seg| {
            const scope: ?usize = if (std.mem.startsWith(u8, seg, "__anon_")) sheet_idx else null;
            cur = self.findChild(cur, seg, scope) orelse return null;
        }
        return self.nodes.items[cur].rank;
    }
};
