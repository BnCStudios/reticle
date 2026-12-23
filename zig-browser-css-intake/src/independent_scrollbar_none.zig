//! Independently retain an ordinary linked scrollbar-width:none declaration.
//! Zero scrollbar chrome is not itself a scrollbox or an input entitlement.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const indexed = @import("indexed_source.zig");
const certified = @import("certified.zig");

const held = error.UnprovedScrollbarWidthOwner;
const rule_cap = 32;
const subject_cap = 32;
const heap_limit = 16 * 1024 * 1024;

pub const Axes = struct {
    x: cascade.Scrollbar.Overflow = .visible,
    y: cascade.Scrollbar.Overflow = .visible,

    fn from(style: cascade.Style) Axes {
        const x = style.overflow_x orelse .visible;
        const y = style.overflow_y orelse .visible;
        return .{ .x = effective(x, y), .y = effective(y, x) };
    }

    fn effective(axis: cascade.Overflow, cross: cascade.Overflow) cascade.Scrollbar.Overflow {
        return switch (axis) {
            .visible => if (cross == .visible or cross == .clip) .visible else .auto,
            .clip => if (cross == .visible or cross == .clip) .clip else .hidden,
            .auto => .auto,
            .scroll => .scroll,
            .hidden => .hidden,
        };
    }

    fn scrolls(axis: cascade.Scrollbar.Overflow) bool {
        return axis == .hidden or axis == .auto or axis == .scroll;
    }

    fn requireZeroChrome(self: Axes, gutter: cascade.Scrollbar.Gutter) !void {
        // Evaluate both ranges even when actual overflow is not exposed.
        // The width:none result must not alter direct/programmatic capability.
        // Use a displayed classic profile too, so stock screenshot suppression
        // is not the reason this proof succeeds.
        const classic: cascade.Scrollbar.Platform = .{ .classic = .{ .displayed = true, .normal_px64 = 15 * 64, .thin_px64 = 10 * 64 } };
        for ([_]cascade.Scrollbar.Overflow{ self.x, self.y }, [_]cascade.Scrollbar.Side{ .block_edge, .inline_edge }) |axis, edge| {
            for ([_]bool{ false, true }) |has_range| {
                const use = try cascade.Scrollbar.used(classic, .none, gutter, axis, has_range, edge);
                if (use.near_px64 != 0 or use.far_px64 != 0 or use.paints_widget or
                    use.programmatic_scroll != (has_range and scrolls(axis)) or
                    use.direct_scroll != (has_range and (axis == .auto or axis == .scroll))) return held;
            }
        }
    }
};

const Stage = enum { display_suppressed, boxless, cascade_default, require_box };
const Claim = struct {
    subject: u32,
    subject_open: usize,
    suppressor: ?u32 = null,
    stage: Stage,
    axes: Axes = .{},
    gutter: cascade.Scrollbar.Gutter = .auto,
};
pub const Kind = enum { display_suppressed, boxless, cascade_default, non_scrollbox, fit_zero_range, clipped_scrollbox, hidden_bfc };
pub const Used = struct { subject: u32, subject_open: usize, kind: Kind, axes: Axes };
pub const Summary = struct {
    matched: usize = 0,
    first: ?Used = null,
};
pub const Proof = struct {
    generation: u64,
    nodes: []const dom.Node,
    claims: [subject_cap]Claim = undefined,
    count: usize = 0,

    /// Only reads the now-complete ordinary layout. The established owners
    /// produced the ink, viewport/element positions, clip, and action bounds.
    /// This module must never clear overflow, edit a box, create a scroll
    /// range, or transfer the frame into a different rendering mode.
    pub noinline fn verifyUsed(self: *const Proof, doc: dom.Document, generation: u64, states: anytype, plans: anytype, boxes: anytype) !Summary {
        if (generation == 0 or generation != self.generation or self.nodes.ptr != doc.nodes.ptr or
            self.nodes.len != doc.nodes.len or states.len != doc.nodes.len or self.count > self.claims.len) return held;
        // A CSS-wide reset can copy a noninherited longhand without a
        // direct scrollbar declaration on that subject (all:inherit).
        // Any live, newly computed none must still have its own claim.
        for (doc.nodes, states, 0..) |node, state, at| {
            if (node.kind != .element or state.hidden or state.computed.style.scrollbar_width != .none) continue;
            const enrolled = for (self.claims[0..self.count]) |claim| {
                if (claim.subject == at + 1) break true;
            } else false;
            if (!enrolled) return held;
        }
        var used: Summary = .{ .matched = self.count };
        for (self.claims[0..self.count]) |claim| {
            const kind: Kind = switch (claim.stage) {
                .display_suppressed => choice: {
                    const suppressor = claim.suppressor orelse return held;
                    for (boxes) |item| {
                        if (item.source_node == 0) {
                            if (item.geometry.actionable) return held;
                            continue;
                        }
                        if (try isWithin(doc, item.source_node, suppressor)) return held;
                    }
                    break :choice .display_suppressed;
                },
                .boxless => choice: {
                    const state = states[claim.subject - 1];
                    if (state.hidden or !state.boxless or state.owner != null or state.computed.style.display != .contents or
                        state.computed.style.scrollbar_width != .none) return held;
                    for (boxes) |item| if (item.source_node == claim.subject or item.geometry.id == claim.subject) return held;
                    break :choice .boxless;
                },
                .cascade_default => choice: {
                    const state = states[claim.subject - 1];
                    if (state.hidden or (state.computed.style.scrollbar_width orelse .auto) != .auto) return held;
                    // The literal did not win. No claim about UA widgets or
                    // any prior pseudo rules follows from a losing value.
                    break :choice .cascade_default;
                },
                .require_box => try verifiedBox(claim, states[claim.subject - 1], plans, boxes),
            };
            if (used.first == null) used.first = .{ .subject = claim.subject, .subject_open = claim.subject_open, .kind = kind, .axes = claim.axes };
        }
        return used;
    }
};

fn verifiedBox(claim: Claim, state: anytype, plans: anytype, boxes: anytype) !Kind {
    const at = state.owner orelse return held;
    const s = state.computed.style;
    if (state.hidden or state.boxless or at >= plans.len or at >= boxes.len or
        s.display == .none or s.display == .contents or s.scrollbar_width != .none or
        (s.scrollbar_gutter orelse .auto) != claim.gutter or !std.meta.eql(Axes.from(s), claim.axes)) return held;
    const plan = &plans[at];
    const item = &boxes[at];
    if (plan.id != claim.subject or plan.generated or plan.style.scrollbar_width != .none or
        item.source_node != claim.subject or item.geometry.id != claim.subject or item.geometry.continuations != null or
        item.geometry.rect.width == 0 or item.geometry.rect.height == 0 or item.control) return held;
    for (boxes, 0..) |other, slot| if (slot != at and other.source_node == claim.subject) return held;
    try claim.axes.requireZeroChrome(claim.gutter);
    if (!Axes.scrolls(claim.axes.x) and !Axes.scrolls(claim.axes.y)) return .non_scrollbox;
    // These are consumers of already-owned layout paths. Merely authoring
    // overflow:auto, hiding visibility, or making a target inert cannot put
    // a box here. No new scroller, range, focus, clipping or input is created.
    if (claim.axes.x == .auto and claim.axes.y == .auto) {
        if (plan.fit_auto_scroll and plan.owned_auto_port == null) return .fit_zero_range;
        if (plan.owned_auto_port != null and !plan.fit_auto_scroll) return .clipped_scrollbox;
    }
    if (claim.axes.x == .hidden and claim.axes.y == .hidden and plan.overflow_hidden_bfc) return .hidden_bfc;
    return held;
}

fn isWithin(doc: dom.Document, source_node: u32, ancestor: u32) !bool {
    if (source_node == 0 or source_node > doc.nodes.len) return held;
    var at: usize = source_node - 1;
    while (true) {
        if (at + 1 == ancestor) return true;
        const parent = doc.nodes[at].parent orelse return false;
        if (parent >= at) return held;
        at = parent;
    }
}

/// Start from the whole compiled sheet, never a passed prefix or the raw
/// 'hidden' bit. A live or boxless claim must then agree with ordinary layout
/// after all used objects, including specialized inner appenders, are settled.
pub noinline fn prove(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, indexes: []const indexed.NodeInfo, sheet: *const cascade.Program, guarded: []const certified.RetainedOffset, generation: u64, out: *Proof) !void {
    if (generation == 0 or !sheet.has_independent_scrollbar_none or sheet.has_scrollbar_appearance or
        indexes.len != doc.nodes.len) return held;
    out.* = .{ .generation = generation, .nodes = doc.nodes };
    var rules: [rule_cap]usize = undefined;
    var rule_count: usize = 0;
    for (0..sheet.count) |ordinal| if (sheet.ruleDeclaresIndependentScrollbarNone(ordinal)) {
        if (rule_count == rules.len) return held;
        rules[rule_count] = ordinal;
        rule_count += 1;
    };
    if (rule_count == 0) return held;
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
        const matches = for (rules[0..rule_count]) |rule| {
            if (try sheet.ruleMatchesPrincipal(rule, element, ancestors[0..count])) break true;
        } else false;
        if (!matches) continue;
        if (!ordinary(element) or out.count == out.claims.len) return held;
        // No new viewport/root propagation or existing control/special media policy.
        for ([_][]const u8{
            "html", "body",   "input", "textarea", "select", "button",   "svg",    "iframe",
            "img",  "canvas", "audio", "video",    "meter",  "progress", "object", "embed",
        }) |tag| if (dom.eq(element.tag, tag)) return held;
        for (ancestors[0..count]) |ancestor| if (!ordinary(ancestor)) return held;
        out.claims[out.count] = try computeClaim(allocator, source, doc, indexes, sheet, guarded, id, parents[0..count], ancestors[0..count]);
        out.count += 1;
    }
}

noinline fn computeClaim(allocator: std.mem.Allocator, source: []const u8, doc: dom.Document, indexes: []const indexed.NodeInfo, sheet: *const cascade.Program, guarded: []const certified.RetainedOffset, subject: usize, parents: []const usize, ancestors: []const cascade.Element) !Claim {
    const root = if (ancestors.len == 0) indexes[subject].element orelse return held else ancestors[ancestors.len - 1];
    if (!root.root or !dom.eq(root.tag, "html")) return held;
    const value = doc.nodes[subject].value;
    const start = @intFromPtr(source.ptr);
    const begin = @intFromPtr(value.ptr);
    if (value.len == 0 or begin <= start) return held;
    const offset = begin - start;
    if (offset >= source.len or value.len > source.len - offset or source[offset - 1] != '<') return held;

    var state: cascade.Computed = .{};
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var k = parents.len + 1;
    while (k != 0) {
        k -= 1;
        const node = if (k == 0) subject else parents[k - 1];
        const element = indexes[node].element orelse return held;
        const inherited = ancestors[k..];
        // A container dependent possibility requires its used eligibility
        // and is outside this independent small owner proof.
        for (guarded) |mark| if (mark.compiled_ordinal) |ordinal| {
            if (try sheet.ruleMatchesPrincipal(ordinal, element, inherited)) return error.UnprovedScrollbarWidthConditional;
        };
        state = try sheet.computeResolvedWithScratchForRender(element, inherited, indexes[node].attrs.style, state, arena.allocator(), allocator);
        if (arena.queryCapacity() > heap_limit) return held;
        if (state.style.display == .none) return .{
            .subject = @intCast(subject + 1),
            .subject_open = offset - 1,
            .stage = .display_suppressed,
            .suppressor = @intCast(node + 1),
        };
    }
    const style = state.style;
    const width = style.scrollbar_width orelse .auto;
    if (width != .auto and width != .none) return held;
    if ((style.direction orelse .ltr) != .ltr) return held;
    const stage: Stage = if (width == .auto) .cascade_default else if (style.display == .contents) .boxless else .require_box;
    return .{ .subject = @intCast(subject + 1), .subject_open = offset - 1, .stage = stage, .axes = Axes.from(style), .gutter = style.scrollbar_gutter orelse .auto };
}

fn ordinary(element: cascade.Element) bool {
    return !element.xml_names and element.html_dir_values == .folded and element.relational_tree_complete and
        !dom.eq(element.tag, "template");
}

const test_source = "<html><body><main hidden><div></div></main><aside></aside></body></html>";
const test_rule = ".target{scrollbar-width:none}";
const test_profile: cascade.SourceProfile = .container_certified_linked_shape_file_list_display_fit;
const test_auth: cascade.CaptureValueAuthority = .{ .independent_scrollbar_none = true };
const TestState = struct { computed: cascade.Computed = .{}, hidden: bool = false, boxless: bool = false, owner: ?usize = null };
const TestPlan = struct {
    id: u32,
    style: cascade.Style = .{ .scrollbar_width = .none },
    generated: bool = false,
    fit_auto_scroll: bool = false,
    owned_auto_port: ?usize = null,
    overflow_hidden_bfc: bool = false,
};
const TestBox = struct {
    source_node: u32 = 4,
    control: bool = false,
    geometry: struct {
        id: u32 = 4,
        continuations: ?u8 = null,
        actionable: bool = false,
        rect: struct { width: u32 = 160, height: u32 = 82 } = .{},
    } = .{},
};

fn proveTest(css: []const u8, guarded: []const certified.RetainedOffset, out: *Proof) !dom.Document {
    const a = std.testing.allocator;
    const doc = try dom.parse(a, test_source, .{});
    errdefer doc.deinit(a);
    try std.testing.expectEqual(@as(usize, 5), doc.nodes.len);
    var rows: [5]indexed.NodeInfo = @splat(.{});
    for (doc.nodes, &rows, 0..) |node, *row, i| row.element = .{
        .tag = node.value,
        .root = i == 0,
        .relational_tree_complete = true,
        .html_dir_values = .folded,
        .attributes = if (i == 2) &.{.{ .name = "hidden" }} else &.{},
        .classes = if (i == 3) &.{"target"} else &.{},
    };
    rows[2].attrs.hidden = true;
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try cascade.parseIntoWithCaptureAuthorities(css, test_profile, sheet, .{}, test_auth);
    try std.testing.expect(!sheet.has_scrollbar_appearance and sheet.has_independent_scrollbar_none);
    try prove(a, test_source, doc, &rows, sheet, guarded, 7, out);
    return doc;
}

test "scrollbar-width:none authenticated owner distinguishes suppressed geometry and raw hidden" {
    var proof: Proof = undefined;
    const doc = try proveTest(test_rule ++ "main{display:none!important}main{display:block}", &.{}, &proof);
    defer doc.deinit(std.testing.allocator);
    var states: [5]TestState = @splat(.{});
    states[3].hidden = true;
    const none = try proof.verifyUsed(doc, 7, &states, &[_]TestPlan{}, &[_]TestBox{});
    try std.testing.expectEqual(Kind.display_suppressed, none.first.?.kind);
    try std.testing.expectEqual(std.mem.indexOf(u8, test_source, "<div>").?, none.first.?.subject_open);
    try std.testing.expectError(held, proof.verifyUsed(doc, 8, &states, &[_]TestPlan{}, &[_]TestBox{}));
    try std.testing.expectError(held, proof.verifyUsed(doc, 7, &states, &[_]TestPlan{}, &[_]TestBox{.{}}));
    const not_suppressed = try proveTest(test_rule ++ "main{visibility:hidden;opacity:0}", &.{}, &proof);
    defer not_suppressed.deinit(std.testing.allocator);
    try std.testing.expect(proof.claims[0].stage == .require_box);
    try std.testing.expectError(held, proof.verifyUsed(not_suppressed, 7, &states, &[_]TestPlan{}, &[_]TestBox{}));
}

test "scrollbar-width:none authenticated existing active and zero-range scrollboxes keep geometry and action bytes" {
    var proof: Proof = undefined;
    const doc = try proveTest(test_rule ++ ".target{overflow:auto}", &.{}, &proof);
    defer doc.deinit(std.testing.allocator);
    var states: [5]TestState = @splat(.{});
    states[3] = .{ .owner = 0, .computed = .{ .style = .{ .scrollbar_width = .none, .overflow_x = .auto, .overflow_y = .auto } } };
    var plan = [_]TestPlan{.{ .id = 4, .owned_auto_port = 2 }};
    const old = [_]TestBox{ .{}, .{ .source_node = 5, .geometry = .{ .id = 5, .actionable = true } } };
    var boxes = old;
    const present = try proof.verifyUsed(doc, 7, &states, &plan, &boxes);
    try std.testing.expectEqual(Kind.clipped_scrollbox, present.first.?.kind);
    try std.testing.expectEqualDeep(old, boxes);
    plan[0].owned_auto_port = null;
    try std.testing.expectError(held, proof.verifyUsed(doc, 7, &states, &plan, &boxes));
    plan[0].fit_auto_scroll = true;
    try std.testing.expectEqual(Kind.fit_zero_range, (try proof.verifyUsed(doc, 7, &states, &plan, &boxes)).first.?.kind);
    states[4].computed.style.scrollbar_width = .none; // CSS-wide transfer to an unproven sibling.
    try std.testing.expectError(held, proof.verifyUsed(doc, 7, &states, &plan, &boxes));
    states[4].computed.style.scrollbar_width = null;
    boxes[0].geometry.id = 5;
    try std.testing.expectError(held, proof.verifyUsed(doc, 7, &states, &plan, &boxes));
}

test "scrollbar-width:none authenticated owner keeps axis fixups and does not certify unknown guarded cascades" {
    var proof: Proof = undefined;
    const tail = ".target{overflow-x:clip;overflow-y:auto}";
    const doc = try proveTest(test_rule ++ tail, &.{}, &proof);
    defer doc.deinit(std.testing.allocator);
    try std.testing.expectEqualDeep(Axes{ .x = .hidden, .y = .auto }, proof.claims[0].axes);
    try proof.claims[0].axes.requireZeroChrome(.stable_both_edges);
    const guarded: certified.RetainedOffset = .{ .flat_offset = test_rule.len, .compiled_offset = test_rule.len, .compiled_ordinal = 1 };
    try std.testing.expectError(error.UnprovedScrollbarWidthConditional, proveTest(test_rule ++ tail, &.{guarded}, &proof));
    try std.testing.expectError(held, proveTest("html{scrollbar-width:none}", &.{}, &proof));
}

test "scrollbar-width:none authenticated value never covers pseudo/inline or other values" {
    const a = std.testing.allocator;
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try std.testing.expectError(error.UnsupportedProperty, cascade.parseIntoWithCaptureAuthorities(test_rule, test_profile, sheet, .{}, .{}));
    for ([_][]const u8{
        "div{scrollbar-width:auto}",         "div{scrollbar-width:thin}", "div{scrollbar-width:inherit}",
        "div{scrollbar-width:var(--none)}",  "div{scrollbar-color:auto}", "div{scrollbar-gutter:stable}",
        "div::before{scrollbar-width:none}",
    }) |source| try std.testing.expectError(error.UnsupportedProperty, cascade.parseIntoWithCaptureAuthorities(source, test_profile, sheet, .{}, test_auth));
    try std.testing.expectError(error.UnsupportedProperty, cascade.checkLinkedCaptureInlineFor("scrollbar-width:none", test_profile));
    try cascade.parseIntoWithCaptureAuthorities("div{scrollbar-width:NoNe!important}", test_profile, sheet, .{}, test_auth);
    try std.testing.expect(sheet.ruleDeclaresIndependentScrollbarNone(0));
}

test "scrollbar-width:none authenticated cascade loss does not claim a residual principal or inherited effect" {
    var proof: Proof = undefined;
    const doc = try proveTest(test_rule ++ ".target{all:inherit!important}", &.{}, &proof);
    defer doc.deinit(std.testing.allocator);
    try std.testing.expectEqual(Stage.cascade_default, proof.claims[0].stage);
    const states: [5]TestState = @splat(.{});
    const used = try proof.verifyUsed(doc, 7, &states, &[_]TestPlan{}, &[_]TestBox{});
    try std.testing.expectEqual(Kind.cascade_default, used.first.?.kind);

    const none_important = ".target{scrollbar-width:none!important}";
    const confirmed = try proveTest(none_important ++ ".target{all:inherit}", &.{}, &proof);
    defer confirmed.deinit(std.testing.allocator);
    try std.testing.expectEqual(Stage.require_box, proof.claims[0].stage);
}

test "scrollbar-width:none authenticated axis mirror is independent of reverse or orthogonal writing" {
    const a = std.testing.allocator;
    const left = Axes.from(.{ .overflow_x = .auto, .overflow_y = .clip });
    const right = Axes.from(.{ .overflow_x = .clip, .overflow_y = .auto });
    try std.testing.expectEqualDeep(Axes{ .x = .auto, .y = .hidden }, left);
    try std.testing.expectEqualDeep(Axes{ .x = .hidden, .y = .auto }, right);
    const zeros = Axes.from(.{ .overflow_x = .clip, .overflow_y = .visible });
    try std.testing.expectEqualDeep(Axes{ .x = .clip, .y = .visible }, zeros);
    try left.requireZeroChrome(.stable_both_edges);
    try right.requireZeroChrome(.stable_both_edges);
    try zeros.requireZeroChrome(.auto);
    const sheet = try a.create(cascade.Program);
    defer a.destroy(sheet);
    try std.testing.expectError(error.UnsupportedValue, cascade.parseIntoWithCaptureAuthorities(test_rule ++ ".target{writing-mode:vertical-rl}", test_profile, sheet, .{}, test_auth));
    var proof: Proof = undefined;
    try std.testing.expectError(held, proveTest(test_rule ++ ".target{direction:rtl}", &.{}, &proof));
}
