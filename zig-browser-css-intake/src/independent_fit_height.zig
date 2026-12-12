//! Certify retained block-axis fit-content against actual computed box ownership.
//! The ordinary layout cannot use it on a live box. Nothing here modifies DOM,
//! cascade order or paint; a newly visible epoch must revalidate.
const std = @import("std");
const cascade = @import("cascade");
const dom = @import("dom");
const indexed = @import("indexed_source.zig");
const certified = @import("certified.zig");

const rule_cap = 32;
const subject_cap = 32;
const heap_limit = 16 * 1024 * 1024;

pub noinline fn verify(allocator: std.mem.Allocator, doc: dom.Document, indexes: []const indexed.NodeInfo, sheet: *const cascade.Program, guarded: []const certified.RetainedOffset) !void {
    if (!sheet.has_independent_fit_height) return;
    if (indexes.len != doc.nodes.len) return error.UnprovedFitHeightOwner;
    var owned: [rule_cap]usize = undefined;
    var rules: usize = 0;
    for (0..sheet.count) |ordinal| if (sheet.ruleDeclaresIndependentFitHeight(ordinal)) {
        if (rules == owned.len) return error.UnprovedFitHeightOwner;
        owned[rules] = ordinal;
        rules += 1;
    };
    if (rules == 0) return error.UnprovedFitHeightOwner;

    for (guarded) |mark| {
        if (mark.compiled_ordinal) |ordinal| {
            const offset = mark.compiled_offset orelse return error.UnprovedFitHeightOwner;
            const actual = sheet.ruleIdentityAt(offset) orelse return error.UnprovedFitHeightOwner;
            if (actual.ordinal != ordinal) return error.UnprovedFitHeightOwner;
        } else if (mark.compiled_offset != null) return error.UnprovedFitHeightOwner;
    }

    var ancestors: [cascade.max_ancestors]cascade.Element = undefined;
    var parents: [cascade.max_ancestors]usize = undefined;
    var subjects: usize = 0;
    for (doc.nodes, indexes, 0..) |node, index, id| {
        if (node.kind != .element) continue;
        const element = index.element orelse return error.UnprovedFitHeightOwner;
        // Do not build ancestry for obviously unrelated selectors on the
        // basis of a raw class scan. CSS matching uses the indexed DOM.
        var count: usize = 0;
        var next = node.parent;
        var child = id;
        while (next) |parent| : (next = doc.nodes[parent].parent) {
            if (parent >= child or count == parents.len) return error.UnprovedFitHeightOwner;
            ancestors[count] = indexes[parent].element orelse return error.UnprovedFitHeightOwner;
            parents[count] = parent;
            count += 1;
            child = parent;
        }
        var considered = false;
        for (owned[0..rules]) |r| if (try sheet.ruleMatchesPrincipal(r, element, ancestors[0..count])) {
            considered = true;
            break;
        };
        if (!considered) continue;
        if (!ordinary(element)) return error.UnprovedFitHeightOwner;
        for (ancestors[0..count]) |ancestor| if (!ordinary(ancestor)) return error.UnprovedFitHeightOwner;
        if (subjects == subject_cap) return error.UnprovedFitHeightOwner;
        subjects += 1;
        // No separate map from an optimized paint owner. Before any branch
        // can bypass regular layout, walk the real DOM with the authentic
        // styles of each ancestor (same inline, layer and variable cascade).
        try verifyChain(allocator, indexes, sheet, guarded, id, parents[0..count], ancestors[0..count]);
    }
}

noinline fn verifyChain(allocator: std.mem.Allocator, indexes: []const indexed.NodeInfo, sheet: *const cascade.Program, guarded: []const certified.RetainedOffset, subject: usize, parents: []const usize, ancestors: []const cascade.Element) !void {
    var state: cascade.Computed = .{};
    const root = if (ancestors.len == 0) indexes[subject].element orelse return error.UnprovedFitHeightOwner else ancestors[ancestors.len - 1];
    if (!root.root or !dom.eq(root.tag, "html")) return error.UnprovedFitHeightOwner;
    var memory: std.heap.ArenaAllocator = .init(allocator);
    defer memory.deinit();
    const proof = memory.allocator();
    var k = parents.len + 1;
    while (k != 0) {
        k -= 1;
        const node = if (k == 0) subject else parents[k - 1];
        const candidate = indexes[node].element orelse return error.UnprovedFitHeightOwner;
        const parent_elements = ancestors[k..];
        for (guarded) |mark| if (mark.compiled_ordinal) |ordinal| {
            if (try sheet.ruleMatchesPrincipal(ordinal, candidate, parent_elements)) return error.UnprovedFitHeightConditional;
        };
        state = try sheet.computeResolvedWithScratch(candidate, parent_elements, indexes[node].attrs.style, state, proof, allocator);
        if (state.style.display == .none) return;
        if (memory.queryCapacity() > heap_limit) return error.UnprovedFitHeightOwner;
    }
    if (cascade.isFitHeight(state.style.height)) return error.UnsupportedUsedIntrinsicBlockSize;
}

fn ordinary(element: cascade.Element) bool {
    return !element.xml_names and element.html_dir_values == .folded and element.relational_tree_complete and
        !dom.eq(element.tag, "template");
}
