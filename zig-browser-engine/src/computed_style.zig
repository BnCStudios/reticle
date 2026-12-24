const std = @import("std");
const css_mod = @import("css");
const dom_runtime_mod = @import("dom_runtime");

const StyleResolver = @import("style_resolver.zig").StyleResolver;
const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const dom_none = dom_runtime_mod.none;

pub const max_style_sheets: usize = 64;
pub const max_container_ancestors: usize = 64;

pub fn evalMatchMedia(
    allocator: std.mem.Allocator,
    query: []const u8,
    media_ctx: css_mod.MediaContext,
) !bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const mq = try css_mod.parser.parseMediaQuery(arena.allocator(), query);
    return mq.matches(media_ctx);
}

/// Whether the policies of the page allowed each `<style>` that has text.
pub const StyleDecisions = std.AutoHashMapUnmanaged(NodeId, bool);

/// Whether the CSS of a `<style>` applies. Without decisions there is no policy.
pub fn styleApplies(decisions: ?*const StyleDecisions, id: NodeId) bool {
    const known = decisions orelse return true;
    return known.get(id) orelse false;
}

pub fn collectStyleTextsFromSubtree(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    root_id: NodeId,
    decisions: ?*const StyleDecisions,
    out: *std.ArrayList([]u8),
    depth: usize,
) !void {
    if (depth > dom.limits.max_depth or out.items.len >= max_style_sheets) return;
    const n = dom.get(root_id) orelse return;
    if (n.kind == .element and std.ascii.eqlIgnoreCase(n.tag, "style")) {
        if (!styleApplies(decisions, root_id)) return;
        const txt = try dom.getChildText(allocator, root_id);
        errdefer allocator.free(txt);
        try out.append(allocator, txt);
        return;
    }
    var child = n.first_child;
    while (child != dom_none) {
        try collectStyleTextsFromSubtree(allocator, dom, child, decisions, out, depth + 1);
        const cn = dom.get(child) orelse break;
        child = cn.next_sibling;
    }
}

pub fn enclosingShadowRoot(dom: *const Dom, node_id: NodeId) ?NodeId {
    var cur = node_id;
    var hops: usize = 0;
    while (cur != dom_none and hops <= dom.limits.max_depth) : (hops += 1) {
        const n = dom.get(cur) orelse return null;
        if (n.isShadowRoot()) return cur;
        cur = n.parent;
    }
    return null;
}

/// Computes the style of one element that nothing else needs. See `StyleResolver`.
pub fn computeElementStyleForDom(
    allocator: std.mem.Allocator,
    dom: *const Dom,
    target_id: NodeId,
    decisions: ?*const StyleDecisions,
    external_stylesheets: []const []const u8,
    media_ctx: css_mod.MediaContext,
    limits: css_mod.Limits,
) !css_mod.ComputedStyle {
    var resolver = StyleResolver.init(allocator);
    defer resolver.deinit();
    _ = try resolver.styleOf(target_id, .{
        .dom = dom,
        .decisions = decisions,
        .external_stylesheets = external_stylesheets,
        .media = media_ctx,
        .limits = limits,
    });
    return resolver.take(target_id);
}

/// Converts a camelCase JS style property name (e.g. `backgroundColor`) into
/// kebab-case CSS property name (`background-color`). Leaves `--custom` intact.
pub fn camelToKebab(buf: []u8, name: []const u8) []const u8 {
    if (std.mem.startsWith(u8, name, "--")) {
        const len = @min(name.len, buf.len);
        @memcpy(buf[0..len], name[0..len]);
        return buf[0..len];
    }
    var out_len: usize = 0;
    for (name) |c| {
        if (std.ascii.isUpper(c)) {
            if (out_len + 2 > buf.len) break;
            buf[out_len] = '-';
            buf[out_len + 1] = std.ascii.toLower(c);
            out_len += 2;
        } else {
            if (out_len + 1 > buf.len) break;
            buf[out_len] = c;
            out_len += 1;
        }
    }
    return buf[0..out_len];
}

/// Converts a kebab-case CSS property name (e.g. `background-color`) into
/// camelCase JS property name (`backgroundColor`). Leaves `--custom` intact.
pub fn kebabToCamel(buf: []u8, name: []const u8) []const u8 {
    if (std.mem.startsWith(u8, name, "--")) {
        const len = @min(name.len, buf.len);
        @memcpy(buf[0..len], name[0..len]);
        return buf[0..len];
    }
    var out_len: usize = 0;
    var upper_next = false;
    for (name) |c| {
        if (c == '-') {
            upper_next = true;
            continue;
        }
        if (out_len >= buf.len) break;
        buf[out_len] = if (upper_next) std.ascii.toUpper(c) else c;
        upper_next = false;
        out_len += 1;
    }
    return buf[0..out_len];
}
