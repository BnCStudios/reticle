//! Ordinary fixed-frame proof for an independently retained literal
//! touch-action declaration. It owns no gesture, hit, action or paint.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const indexed = @import("indexed_source.zig");
const certified = @import("certified.zig");

const held = error.UnprovedDormantTouchOwner;
const rule_cap = 32;
const subject_cap = 32;
const heap_limit = 16 * 1024 * 1024;

pub const Claim = struct { subject: u32, suppressor: u32, subject_open: usize, suppressor_open: usize };
pub const Proof = struct {
    frame: cascade.TouchAction.Initial,
    nodes: []const dom.Node,
    claims: [subject_cap]Claim = undefined,
    count: usize = 0,

    pub fn first(self: *const Proof) ?Claim {
        return if (self.count != 0) self.claims[0] else null;
    }

    /// The authentically computed suppressor's entire subtree must also
    /// be absent from final ordinary owners, not just the activation map.
    pub noinline fn verifyUsed(self: *const Proof, doc: dom.Document, generation: u64, boxes: anytype) !void {
        try self.frame.admit(generation, .presentation);
        if (self.nodes.ptr != doc.nodes.ptr or self.nodes.len != doc.nodes.len or self.count > self.claims.len) return held;
        for (boxes) |item| {
            const source = item.source_node;
            if (source == 0) {
                if (item.geometry.actionable) return held;
                continue;
            }
            if (source > doc.nodes.len) return held;
            var next: ?usize = source - 1;
            while (next) |node| {
                for (self.claims[0..self.count]) |claim| if (node + 1 == claim.suppressor) return held;
                if (doc.nodes[node].parent) |parent| {
                    if (parent >= node) return held;
                    next = parent;
                } else next = null;
            }
        }
    }
};

/// Called only after all linked rule admission/compilation and registration
/// checks finish, never against a partly accepted prefix or a raw hidden bit.
pub noinline fn prove(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, indexes: []const indexed.NodeInfo, sheet: *const cascade.Program, guarded: []const certified.RetainedOffset, initial: cascade.TouchAction.Initial, out: *Proof) !void {
    try initial.admit(initial.generation, .presentation);
    if (!sheet.has_independent_dormant_touch or !sheet.has_touch_action or indexes.len != doc.nodes.len) return held;
    out.* = .{ .frame = initial, .nodes = doc.nodes };
    var owned: [rule_cap]usize = undefined;
    var rules: usize = 0;
    for (0..sheet.count) |ordinal| if (sheet.ruleDeclaresDormantTouch(ordinal)) {
        if (rules == owned.len) return held;
        owned[rules] = ordinal;
        rules += 1;
    };
    if (rules == 0) return held;

    for (guarded) |mark| {
        if (mark.compiled_ordinal) |ordinal| {
            const offset = mark.compiled_offset orelse return held;
            const actual = sheet.ruleIdentityAt(offset) orelse return held;
            if (actual.ordinal != ordinal) return held;
        } else if (mark.compiled_offset != null) return held;
    }

    var ancestors: [cascade.max_ancestors]cascade.Element = undefined;
    var parents: [cascade.max_ancestors]usize = undefined;
    for (doc.nodes, indexes, 0..) |node, index, id| {
        if (node.kind != .element) continue;
        const element = index.element orelse return held;
        var count: usize = 0;
        var child = id;
        var next = node.parent;
        while (next) |parent| : (next = doc.nodes[parent].parent) {
            if (parent >= child or count == parents.len) return held;
            ancestors[count] = indexes[parent].element orelse return held;
            parents[count] = parent;
            count += 1;
            child = parent;
        }
        const matched = for (owned[0..rules]) |rule| {
            if (try sheet.ruleMatchesPrincipal(rule, element, ancestors[0..count])) break true;
        } else false;
        if (!matched) continue;
        if (!ordinary(element) or out.count == out.claims.len) return held;
        for (ancestors[0..count]) |ancestor| if (!ordinary(ancestor)) return held;
        const suppressor = try winningSuppressor(allocator, indexes, sheet, guarded, id, parents[0..count], ancestors[0..count]);
        out.claims[out.count] = .{
            .subject = @intCast(id + 1),
            .suppressor = @intCast(suppressor + 1),
            .subject_open = try opening(source, doc.nodes[id]),
            .suppressor_open = try opening(source, doc.nodes[suppressor]),
        };
        out.count += 1;
    }
}

noinline fn winningSuppressor(allocator: std.mem.Allocator, indexes: []const indexed.NodeInfo, sheet: *const cascade.Program, guarded: []const certified.RetainedOffset, subject: usize, parents: []const usize, ancestors: []const cascade.Element) !usize {
    var state: cascade.Computed = .{};
    const root = if (ancestors.len == 0) indexes[subject].element orelse return held else ancestors[ancestors.len - 1];
    if (!root.root or !dom.eq(root.tag, "html")) return held;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    var k = parents.len + 1;
    while (k != 0) {
        k -= 1;
        const node = if (k == 0) subject else parents[k - 1];
        const element = indexes[node].element orelse return held;
        const parent_elements = ancestors[k..];
        // A container-dependent winner needs a different used-layout
        // owner; do not assume its branch is inactive (even if display
        // would otherwise come from a literal 'none').
        for (guarded) |mark| if (mark.compiled_ordinal) |ordinal| {
            if (try sheet.ruleMatchesPrincipal(ordinal, element, parent_elements)) return error.UnprovedDormantTouchConditional;
        };
        state = try sheet.computeResolvedWithScratch(element, parent_elements, indexes[node].attrs.style, state, arena.allocator(), allocator);
        if (arena.queryCapacity() > heap_limit) return held;
        if (state.style.display == .none) return node;
    }
    // Opacity, aria-hidden, HTML hidden source, pointer-events and
    // display:contents do not attest absence of a touch target.
    return held;
}

fn opening(source: []const u8, node: dom.Node) !usize {
    if (node.kind != .element or node.value.len == 0) return held;
    const start = @intFromPtr(source.ptr);
    const begin = @intFromPtr(node.value.ptr);
    if (begin <= start) return held;
    const offset = begin - start;
    if (offset >= source.len or node.value.len > source.len - offset or source[offset - 1] != '<') return held;
    return offset - 1;
}

fn ordinary(element: cascade.Element) bool {
    return !element.xml_names and element.html_dir_values == .folded and element.relational_tree_complete and
        !dom.eq(element.tag, "template");
}

const test_source = "<html><body><main hidden><div><button></button></div></main><button></button></body></html>";
const test_profile = cascade.SourceProfile.container_certified_linked_shape_file_list_display_fit;
const test_authority: cascade.CaptureValueAuthority = .{ .independent_dormant_touch = true };
const test_rule = ".target{touch-action:manipulation}";

fn proveTest(css: []const u8, guarded: []const certified.RetainedOffset, inline_on_main: ?[]const u8, fixture: *Proof) !dom.Document {
    const a = std.testing.allocator;
    const doc = try dom.parse(a, test_source, .{});
    errdefer doc.deinit(a);
    try std.testing.expectEqual(@as(usize, 6), doc.nodes.len);
    var rows: [6]indexed.NodeInfo = @splat(.{});
    for (doc.nodes, &rows, 0..) |node, *row, i| row.element = .{
        .tag = node.value,
        .root = i == 0,
        .relational_tree_complete = true,
        .html_dir_values = .folded,
        .attributes = if (i == 2) &.{.{ .name = "hidden", .value = "" }} else &.{},
        .classes = if (i == 4) &.{"target"} else &.{},
    };
    rows[2].attrs.style = inline_on_main;
    rows[2].attrs.hidden = true;
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try cascade.parseIntoWithCaptureAuthorities(css, test_profile, sheet, .{}, test_authority);
    try prove(a, test_source, doc, &rows, sheet, guarded, try cascade.TouchAction.Initial.seal(7, true, true, true, false), fixture);
    return doc;
}

test "dormant touch no-target proof binds winning ordinary display and final used owners" {
    var proof: Proof = undefined;
    const doc = try proveTest(test_rule ++ "main{display:none!important}main{display:block}", &.{}, null, &proof);
    defer doc.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), proof.count);
    const actual = proof.first() orelse return error.TestExpectedEqual;
    try std.testing.expectEqualDeep(Claim{
        .subject = 5,
        .suppressor = 3,
        .subject_open = std.mem.indexOf(u8, test_source, "<button>").?,
        .suppressor_open = std.mem.indexOf(u8, test_source, "<main").?,
    }, actual);
    const Owner = struct { source_node: u32, geometry: struct { actionable: bool = false } = .{} };
    try proof.verifyUsed(doc, 7, &[_]Owner{.{ .source_node = 6, .geometry = .{ .actionable = true } }});
    try std.testing.expectError(held, proof.verifyUsed(doc, 7, &[_]Owner{.{ .source_node = 4 }}));
    try std.testing.expectError(held, proof.verifyUsed(doc, 7, &[_]Owner{.{ .source_node = 0, .geometry = .{ .actionable = true } }}));
    try std.testing.expectError(error.UnsupportedActiveGesture, proof.verifyUsed(doc, 8, &[_]Owner{}));
    const other = try dom.parse(std.testing.allocator, test_source, .{});
    defer other.deinit(std.testing.allocator);
    try std.testing.expectError(held, proof.verifyUsed(other, 7, &[_]Owner{}));
    try std.testing.expectError(error.UnsupportedActiveGesture, proof.frame.admit(7, .direct_pointer_start));
    try std.testing.expectError(error.UnsupportedActiveGesture, proof.frame.admit(7, .direct_pointer_continue));
    try std.testing.expectError(error.UnsupportedActiveGesture, proof.frame.admit(7, .synthetic_active_pointer));
}

test "dormant touch raw hidden or opacity never overrides the authentic computed display" {
    var proof: Proof = undefined;
    try std.testing.expectError(held, proveTest(test_rule, &.{}, null, &proof));
    try std.testing.expectError(held, proveTest(test_rule ++ "main{display:none}main{display:block}", &.{}, null, &proof));
    try std.testing.expectError(held, proveTest(test_rule ++ "main{display:none!important}", &.{}, "display:block!important", &proof));
    try std.testing.expectError(held, proveTest(test_rule ++ "main{visibility:hidden;opacity:0;pointer-events:none}", &.{}, null, &proof));
    try std.testing.expectError(held, proveTest(test_rule ++ "main{display:contents}", &.{}, null, &proof));
    const doc = try proveTest(test_rule ++ ".target{display:none}", &.{}, null, &proof);
    defer doc.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u32, 5), proof.first().?.suppressor);
}

test "dormant touch requires verified conditional identities and a proved winner" {
    var proof: Proof = undefined;
    const css = test_rule ++ "main{display:none}";
    const mark: certified.RetainedOffset = .{ .flat_offset = test_rule.len, .compiled_ordinal = 1, .compiled_offset = test_rule.len };
    try std.testing.expectError(error.UnprovedDormantTouchConditional, proveTest(css, &.{mark}, null, &proof));
    try std.testing.expectError(held, proveTest(css, &.{.{ .flat_offset = test_rule.len, .compiled_ordinal = 0, .compiled_offset = test_rule.len }}, null, &proof));
}

test "dormant touch admission remains literal linked and has no unrelated declaration authority" {
    const a = std.testing.allocator;
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try std.testing.expectError(error.UnsupportedProperty, cascade.parseInto(test_rule, test_profile, sheet));
    try std.testing.expectError(error.UnsupportedProperty, cascade.parseIntoWithCaptureAuthorities(test_rule, .inline_only, sheet, .{}, test_authority));
    for ([_][]const u8{
        ".target{touch-action:none}",                 ".target{touch-action:var(--value,manipulation)}",
        ".target::before{touch-action:manipulation}", ".target{scrollbar-width:thin}",
        ".target{scale:1}",
    }) |not_dormant|
        try std.testing.expectError(error.UnsupportedProperty, cascade.parseIntoWithCaptureAuthorities(not_dormant, test_profile, sheet, .{}, test_authority));
    try cascade.parseIntoWithCaptureAuthorities(test_rule, test_profile, sheet, .{}, test_authority);
    try std.testing.expect(sheet.has_touch_action and sheet.has_independent_dormant_touch and sheet.ruleDeclaresDormantTouch(0));
    try std.testing.expect(!sheet.has_author_scale and !sheet.has_scrollbar_appearance);
}
