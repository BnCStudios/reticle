//! Opt-in author collection through the actual media, cascade layer,
//! admission and compact compiler stages. This does not paint, perform
//! container selection or expose an unguarded conditional Program.
const std = @import("std");
const cascade = @import("cascade");
const media = @import("media.zig");
const certified = @import("certified.zig");
const author_layers = @import("layer_plan.zig");
const raw_plan = @import("rule_plan.zig");

pub const Generation = u64;
pub const max_guard_depth = 4;
pub const GuardChain = struct {
    ids: [max_guard_depth]raw_plan.Id = @splat(0),
    len: usize = 0,

    pub fn entries(self: *const GuardChain) []const raw_plan.Id {
        return self.ids[0..self.len];
    }
};
pub const QueryMark = struct {
    compiled_ordinal: usize, // zero-based program rule index
    compiled_offset: usize, // offset in final certified compiler bytes
    layer_rank: ?u5,
    stylesheet_sha256: [32]u8,
    original_rule: raw_plan.Span,
    original_leaf: raw_plan.Id,
    scopes: GuardChain, // exact source @container ancestors, outermost first
};

pub const Candidate = struct {
    generation: Generation,
    source_plan: raw_plan.Plan,
    // These bytes are the carrier for a subsequent per-subject frontier,
    // never a declaration of unconditional paint semantics.
    compiler_input: []const u8,
    layer_marks: []const cascade.RuleLayer,
    guards: []const QueryMark,
    compiled_rule_count: usize,
    original_guard_candidates: usize,
    certificate: certified.Receipt,

    pub fn guardlessSource(self: Candidate) error{ContainerFrontierRequired}![]const u8 {
        if (self.guards.len != 0) return error.ContainerFrontierRequired;
        return self.compiler_input;
    }

    pub fn deinit(self: *Candidate, allocator: std.mem.Allocator) void {
        allocator.free(self.guards);
        allocator.free(self.layer_marks);
        allocator.free(self.compiler_input);
        self.* = undefined;
    }
};
pub const Options = struct {
    generation: Generation,
    width: u32,
    height: u32,
    motion: media.MotionPreference = .no_preference,
    scheme: media.ColorPreference = .light,
};

fn evidence(raw: []const u8) media.FeatureState {
    return switch (cascade.declarationEvidence(raw)) {
        .supported => .supported,
        .rejected => .rejected,
        .unproven => .unproven,
    };
}
fn conditionalScope(plan: *const raw_plan.Plan, mark: raw_plan.Mark) ?raw_plan.Id {
    var at = mark.parent;
    while (at) |id| : (at = plan.marks[id].parent)
        if (plan.marks[id].kind == .container_scope) return id;
    return null;
}
pub fn guardChain(plan: *const raw_plan.Plan, mark: raw_plan.Mark) error{UnprovedNestedContainerScope}!GuardChain {
    var chain: GuardChain = .{};
    var at = mark.parent;
    var ceiling = mark.order;
    while (at) |id| {
        if (id >= plan.count or id >= ceiling) return error.UnprovedNestedContainerScope;
        ceiling = id;
        const parent = plan.marks[id];
        if (parent.kind == .container_scope) {
            if (chain.len == max_guard_depth) return error.UnprovedNestedContainerScope;
            chain.ids[chain.len] = id;
            chain.len += 1;
        }
        at = parent.parent;
    }
    std.mem.reverse(raw_plan.Id, chain.ids[0..chain.len]);
    return chain;
}

fn byRawStart(plan: *const raw_plan.Plan, offset: usize) ?raw_plan.Mark {
    var lo: usize = 0;
    var hi: usize = plan.count;
    while (lo < hi) {
        const at = lo + (hi - lo) / 2;
        const mark = plan.marks[at];
        if (mark.whole.start < offset) {
            lo = at + 1;
        } else if (mark.whole.start > offset) {
            hi = at;
        } else return if (mark.kind == .qualified) mark else null;
    }
    return null;
}
fn compilerLayer(marks: []const cascade.RuleLayer, offset: usize) ?u5 {
    for (marks) |mark| {
        if (mark.offset == offset) return mark.rank;
        if (mark.offset > offset) break;
    }
    return null;
}

/// Prepare a single stylesheet in a bounded stylesheet-only collection
/// transaction. No caller-owned output is changed on any error. Width and
/// height are used *only* by established outer @media evaluation. Raw
/// container rules are guards, never evaluated against a viewport or DOM here.
pub fn collect(allocator: std.mem.Allocator, source: []const u8, options: Options, index: certified.Index) !Candidate {
    if (options.generation == 0 or options.width == 0 or options.height == 0) return error.UnprovedContainerGeneration;
    const authored = try raw_plan.parse(source);
    const bound = try authored.bind(source);
    const carrier = try allocator.dupe(u8, source);
    defer allocator.free(carrier);
    var original_count: usize = 0;

    for (authored.entries()) |mark| {
        // Nested layers could change the global layer table even though a
        // guard does not match. Keep their proof separate. Nested size and
        // media groups have no such effects: media remains in the carrier
        // and retains its own independent viewport predicate.
        const within_container = conditionalScope(&authored, mark) != null;
        if (within_container and (mark.kind == .layer_order or mark.kind == .layer_scope))
            return error.UnprovedNestedContainerScope;
        if (mark.kind == .container_scope) {
            const chain = try guardChain(&authored, mark);
            if (chain.len == max_guard_depth) return error.UnprovedNestedContainerScope;
            _ = try bound.query(mark.order);
            const body = mark.body.?;
            @memset(carrier[mark.whole.start..body.start], ' ');
            @memset(carrier[body.end..mark.whole.end], ' ');
        } else if (mark.kind == .qualified and within_container) {
            original_count += 1;
        }
    }
    const flat = try allocator.alloc(u8, carrier.len);
    defer allocator.free(flat);
    var stored_origins: [raw_plan.max_marks]media.Origin = undefined;
    var origins: media.Origins = .{ .source = carrier, .storage = &stored_origins };
    var layer_storage: [raw_plan.max_marks]author_layers.Mark = undefined;
    var layer_plan = author_layers.Plan.init(&layer_storage);
    const flat_len = try media.flattenCertifiedWithOrigins(carrier, options.width, options.height, flat, evidence, options.motion, options.scheme, .{}, &layer_plan, &origins);
    var mapping: [raw_plan.max_marks]certified.RetainedOffset = undefined;
    for (origins.storage[0..origins.count], mapping[0..origins.count]) |source_mark, *target| {
        // Every emitted rule traces to the exact original qualified source,
        // including identical bodies repeated across sibling conditions.
        const raw = byRawStart(&authored, source_mark.stylesheet_offset) orelse return error.UnprovedContainerOffset;
        const original = try bound.slice(raw.whole);
        if (!std.mem.startsWith(u8, flat[source_mark.flat_offset..flat_len], original))
            return error.UnprovedContainerOffset;
        target.* = .{ .flat_offset = source_mark.flat_offset };
    }
    var cert: certified.Receipt = .{};
    var compiled_layers: [raw_plan.max_marks]cascade.RuleLayer = undefined;
    var layered: certified.Layers = .{ .plan = &layer_plan, .out = &compiled_layers };
    // The proof projector returns an arena-managed prefix, not an owned
    // allocation with that shortened length. Copy exactly the final bytes.
    var projection_arena: std.heap.ArenaAllocator = .init(allocator);
    defer projection_arena.deinit();
    const projected = try certified.projectLayeredWithOffsets(projection_arena.allocator(), allocator, flat[0..flat_len], &.{}, index, &cert, &layered, .portable, mapping[0..origins.count], .container_inline);
    const compiler_input = try allocator.dupe(u8, projected);
    errdefer allocator.free(compiler_input);

    // Validate exact candidate with the real compiler, then discard the
    // Program. There is no unguarded style compute path from this API.
    const program = try allocator.create(cascade.Program);
    defer allocator.destroy(program);
    var compilation_arena: std.heap.ArenaAllocator = .init(allocator);
    defer compilation_arena.deinit();
    try cascade.parseCompactLayeredInto(compiler_input, .container_inline, program, compilation_arena.allocator(), layered.out[0..layered.written]);
    if (program.count != cert.rules_admitted) return error.UnprovedContainerOffset;

    var guards: [raw_plan.max_marks]QueryMark = undefined;
    var guard_count: usize = 0;
    for (origins.storage[0..origins.count], mapping[0..origins.count]) |origin, mapped| {
        const final = mapped.compiled_offset orelse continue; // exact proof removed fully absent/invalid leaf
        const ordinal = mapped.compiled_ordinal orelse return error.UnprovedContainerOffset;
        if (ordinal >= program.count or final >= compiler_input.len) return error.UnprovedContainerOffset;
        const mark = byRawStart(&authored, origin.stylesheet_offset) orelse return error.UnprovedContainerOffset;
        const scopes = try guardChain(&authored, mark);
        if (scopes.len != 0) {
            guards[guard_count] = .{
                .compiled_ordinal = ordinal,
                .compiled_offset = final,
                .layer_rank = compilerLayer(layered.out[0..layered.written], final),
                .stylesheet_sha256 = authored.sha256,
                .original_rule = mark.whole,
                .original_leaf = mark.order,
                .scopes = scopes,
            };
            guard_count += 1;
        }
    }
    const guard_slice = try allocator.dupe(QueryMark, guards[0..guard_count]);
    errdefer allocator.free(guard_slice);
    return .{
        .generation = options.generation,
        .source_plan = authored,
        .compiler_input = compiler_input,
        .layer_marks = try allocator.dupe(cascade.RuleLayer, layered.out[0..layered.written]),
        .guards = guard_slice,
        .compiled_rule_count = program.count,
        .original_guard_candidates = original_count,
        .certificate = cert,
    };
}

const Index = struct {
    const self = @as(u8, 0);
    fn contains(_: *const anyopaque, kind: certified.Kind, term: []const u8) bool {
        return !(kind == .id and std.mem.eql(u8, term, "missing"));
    }
    const proof: certified.Index = .{ .ctx = &self, .contains = contains };
};
const a = std.testing.allocator;

test "both named size candidates remain guarded through actual media layers and native compilation" {
    const source =
        "@layer reset,override;" ++
        "@layer reset{#x{background-color:red}}" ++
        "@layer override{@media (min-width:700px){@container shell (min-width:420px){#x{background-color:lime}#y{color:blue}}}}" ++
        "#tail{color:black}";
    var wide = try collect(a, source, .{ .generation = 8, .width = 800, .height = 600 }, Index.proof);
    defer wide.deinit(a);
    try std.testing.expectEqual(@as(usize, 4), wide.compiled_rule_count);
    try std.testing.expectEqual(@as(usize, 2), wide.guards.len);
    try std.testing.expectError(error.ContainerFrontierRequired, wide.guardlessSource());
    const bound = try wide.source_plan.bind(source);
    for (wide.guards, 1..) |guard, i| {
        try std.testing.expectEqual(i, guard.compiled_ordinal);
        try std.testing.expectEqual(@as(?u5, 1), guard.layer_rank);
        try std.testing.expectEqual(wide.source_plan.sha256, guard.stylesheet_sha256);
        try std.testing.expectEqualStrings("shell", (try bound.query(guard.scopes.entries()[0])).name.?);
        try std.testing.expect(std.mem.startsWith(u8, wide.compiler_input[guard.compiled_offset..], try bound.slice(guard.original_rule)));
        const container = try bound.mark(guard.scopes.entries()[0]);
        const parent_media = try bound.mark(container.parent.?);
        const parent_layer = try bound.mark(parent_media.parent.?);
        try std.testing.expectEqual(raw_plan.Kind.media_scope, parent_media.kind);
        try std.testing.expectEqual(raw_plan.Kind.layer_scope, parent_layer.kind);
    }
    var narrow = try collect(a, source, .{ .generation = 9, .width = 680, .height = 600 }, Index.proof);
    defer narrow.deinit(a);
    try std.testing.expectEqual(@as(usize, 2), narrow.compiled_rule_count);
    try std.testing.expectEqual(@as(usize, 2), narrow.original_guard_candidates);
    try std.testing.expectEqual(@as(usize, 0), narrow.guards.len);
    try std.testing.expectEqualStrings("#x{background-color:red}#tail{color:black}", try narrow.guardlessSource());

    var output: [source.len]u8 = undefined;
    var ls: [8]author_layers.Mark = undefined;
    var layers = author_layers.Plan.init(&ls);
    // Non-opt-in rendering path still refuses the original source.
    try std.testing.expectError(error.UnsupportedAtRule, media.flattenCertifiedWithLayers(source, 800, 600, &output, evidence, .no_preference, .light, .{}, &layers, 0));
}

test "removed absence shifts compiler offsets but preserves two identical guarded originals" {
    const source = "#before{color:red}" ++
        "@container not (min-width:28rem){#missing{color:yellow}#target{color:lime}}" ++
        "@container main (min-width:1200px){#target{color:lime}}#after{color:black}";
    var candidate = try collect(a, source, .{ .generation = 10, .width = 1900, .height = 700 }, Index.proof);
    defer candidate.deinit(a);
    try std.testing.expectEqual(@as(usize, 4), candidate.compiled_rule_count);
    try std.testing.expectEqual(@as(usize, 3), candidate.original_guard_candidates);
    try std.testing.expectEqual(@as(usize, 2), candidate.guards.len);
    const bound = try candidate.source_plan.bind(source);
    for (candidate.guards, 1..) |guard, i| {
        try std.testing.expectEqual(i, guard.compiled_ordinal);
        try std.testing.expectEqualStrings("#target{color:lime}", try bound.slice(guard.original_rule));
        try std.testing.expectEqual(@as(?u5, null), guard.layer_rank);
    }
    const first = candidate.guards[0];
    const second = candidate.guards[1];
    try std.testing.expect(first.original_rule.start < second.original_rule.start);
    try std.testing.expect(first.compiled_offset < second.compiled_offset);
    try std.testing.expect((try bound.query(first.scopes.entries()[0])).negated);
    try std.testing.expectEqualStrings("main", (try bound.query(second.scopes.entries()[0])).name.?);
    try std.testing.expect(std.mem.indexOf(u8, candidate.compiler_input, "missing") == null);
}

test "collector cannot erase unsupported declarations or nested container contexts" {
    const o: Options = .{ .generation = 11, .width = 800, .height = 600 };
    try std.testing.expectError(error.UnprovedNestedContainerScope, collect(a, "@container (min-width:20px){@layer newer{#x{color:red}}}", o, Index.proof));
    try std.testing.expectError(error.UnprovedCondition, collect(a, "@container style(--x:y){#x{color:red}}", o, Index.proof));
    try std.testing.expectError(error.UncertifiedStylesheet, collect(a, "@container (min-width:20px){#x{future-appearance:mystery}}", o, Index.proof));
    // Source-only planner can retain these authored escaped leaves, but the
    // real certifier still refuses their escaped selector tokens here.
    try std.testing.expectError(error.UncertifiedStylesheet, collect(a, @embedFile("authored-container-rem.css"), o, Index.proof));
    try std.testing.expectError(error.UncertifiedStylesheet, collect(a, @embedFile("authored-container-px.css"), o, Index.proof));
}

test "nested size chains keep distinct exact guard spans and outer author layers through media" {
    const source =
        "@layer base,override;@layer override{" ++
        "@container (width > 40px){@media (min-width:700px){@container (width < 90px){#target{color:lime}}}}" ++
        "@container (width > 40px){@container (width < 100px){#target{color:lime}}}" ++
        "}";
    var wide = try collect(a, source, .{ .generation = 11, .width = 800, .height = 600 }, Index.proof);
    defer wide.deinit(a);
    const bound = try wide.source_plan.bind(source);
    try std.testing.expectEqual(@as(usize, 2), wide.guards.len);
    for (wide.guards, 0..) |guard, i| {
        const seq = guard.scopes.entries();
        const leaf = try bound.mark(guard.original_leaf);
        try std.testing.expectEqual(i, guard.compiled_ordinal);
        try std.testing.expectEqual(@as(usize, 2), seq.len);
        try std.testing.expect(seq[0] < seq[1] and seq[1] < guard.original_leaf);
        try std.testing.expectEqual(@as(?u5, 1), guard.layer_rank);
        try std.testing.expectEqual(leaf.whole, guard.original_rule);
        try std.testing.expectEqualStrings("(width > 40px)", std.mem.trim(u8, try bound.slice((try bound.mark(seq[0])).prelude), " "));
        try std.testing.expectEqualStrings(if (i == 0) "(width < 90px)" else "(width < 100px)", std.mem.trim(u8, try bound.slice((try bound.mark(seq[1])).prelude), " "));
    }
    try std.testing.expect(wide.guards[0].scopes.ids[0] != wide.guards[1].scopes.ids[0]);
    var narrow = try collect(a, source, .{ .generation = 12, .width = 680, .height = 600 }, Index.proof);
    defer narrow.deinit(a);
    try std.testing.expectEqual(@as(usize, 1), narrow.guards.len);
    try std.testing.expectEqual(@as(usize, 2), narrow.original_guard_candidates);
    try std.testing.expectEqual(wide.guards[1].scopes, narrow.guards[0].scopes);
    try std.testing.expectEqual(@as(usize, 0), narrow.guards[0].compiled_ordinal);
}
