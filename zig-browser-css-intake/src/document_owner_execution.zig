//! A synchronous owner of one complete native document attempt. The same
//! byte/work account is borrowed by source, layout, material and painter.
//! No allocator, lease or pointer is embedded in the freely copied Frame.
const std = @import("std");
const lease = @import("document_owner_lease.zig");
const layout = @import("layout");
const material = @import("snapshot_owner_material.zig");

pub const held = error.UnprovedDocumentOwnerExecution;
pub const Budget = lease.Charge;
/// Existing guarded exact-capture byte/work budget. This does not grant
/// an expanded planner, viewport, retained slot, or layout by itself.
pub const exact_capture_budget: Budget = .{ .bytes = 128 * 1024 * 1024, .work = 8_000_000 };
pub const Phase = enum { idle, collecting, collected, geometry, frame, painting, consumed, failed };
const Viewport = struct { width: u32, height: u32, scroll: u32 };

pub const Receipt = struct {
    generation: u64,
    owners: usize,
    sources: usize,
    owner_high_bytes: usize,
    charged_work: usize,
};

pub const ChargeStage = enum { collect, steps_partition, counted_outer, expanded_descriptors, final_material, other };
pub const ChargeFailure = struct {
    stage: ChargeStage,
    requested_bytes: usize,
    requested_work: usize,
    live_bytes: usize,
    live_work: usize,
    max_bytes: usize,
    max_work: usize,
    byte_short: bool,
    work_short: bool,

    fn inspect(stage: ChargeStage, account: *const lease.Account, bytes: usize, work: usize) ChargeFailure {
        return .{
            .stage = stage,
            .requested_bytes = bytes,
            .requested_work = work,
            .live_bytes = account.live_bytes,
            .live_work = account.live_work,
            .max_bytes = account.byte_limit,
            .max_work = account.work_limit,
            .byte_short = bytes > account.byte_limit -| account.live_bytes,
            .work_short = work > account.work_limit -| account.live_work,
        };
    }
};

pub const StepsCensus = struct { original: usize, outside: usize, direct: usize };

pub const Execution = struct {
    account: lease.Account,
    generation: u64,
    phase: Phase = .idle,
    issued: ?lease.Lease = null,
    viewport: ?Viewport = null,
    native_geometry_digest: ?[32]u8 = null,
    settled_digest: ?[32]u8 = null,
    steps_census: ?StepsCensus = null,
    final_steps: ?material.Witness = null,
    first_charge_failure: ?ChargeFailure = null,

    pub fn init(backing: std.mem.Allocator, generation: u64, cap: Budget) Execution {
        return .{ .account = .{ .backing = backing, .byte_limit = cap.bytes, .work_limit = cap.work }, .generation = generation };
    }

    pub noinline fn prepareExactCaptureOffer(a: std.mem.Allocator) !*Execution {
        const own = try a.create(Execution);
        own.* = .init(a, 1, exact_capture_budget);
        return own;
    }

    pub fn start(self: *Execution) !void {
        if (self.phase != .idle or self.generation == 0 or self.account.live_bytes != 0 or self.account.live_work != 0) return held;
        self.phase = .collecting;
    }

    pub fn allocator(self: *Execution) std.mem.Allocator {
        return self.account.allocator();
    }

    pub fn accept(self: *Execution, source: lease.Lease) !void {
        if (self.phase != .collecting or self.issued != null or source.page != &self.account or source.generation != self.generation) return held;
        self.issued = source;
        self.phase = .collected;
    }

    pub fn charge(self: *Execution, bytes: usize, owner_work: usize) !void {
        try self.chargeAt(.other, bytes, owner_work);
    }

    pub fn chargeAt(self: *Execution, stage: ChargeStage, bytes: usize, owner_work: usize) !void {
        self.account.reserveWork(.{ .bytes = bytes, .work = owner_work }) catch |e| {
            if (self.first_charge_failure == null)
                self.first_charge_failure = ChargeFailure.inspect(stage, &self.account, bytes, owner_work);
            return e;
        };
    }

    /// A named capacity diagnostic is a read, not a reservation or a
    /// substitute for a future true Block text/work census.
    pub fn inspectCharge(self: *const Execution, stage: ChargeStage, bytes: usize, owner_work: usize) ChargeFailure {
        return ChargeFailure.inspect(stage, &self.account, bytes, owner_work);
    }

    pub fn recordSteps(self: *Execution, census: StepsCensus) !void {
        const kept = self.issued orelse return held;
        if (self.phase != .collected or self.steps_census != null or census.original != kept.keys.len or
            census.outside == 0 or census.outside >= census.original or census.direct == 0)
            return held;
        self.steps_census = census;
    }

    pub fn attachSteps(self: *Execution, staged: material.Witness, page: anytype, doc: anytype, options: layout.Options) !void {
        const census = self.steps_census orelse return held;
        const kept = self.issued orelse return held;
        if (self.phase != .geometry or self.final_steps != null or census.original != staged.owners or staged.generation != self.generation)
            return held;
        try self.chargeAt(.final_material, 0, try frameWork(doc.boxes.len, doc.lines.len));
        var proof = staged;
        try proof.seal(page, doc, kept.view(), options);
        self.final_steps = proof;
    }

    pub fn verifyFinalMaterial(self: *Execution, page: anytype, doc: anytype, options: layout.Options) !void {
        if (self.phase != .painting) return held;
        if (self.steps_census == null) {
            if (self.final_steps != null) return held;
            return;
        }
        const kept = self.issued orelse return held;
        const proof = if (self.final_steps) |*p| p else return material.held;
        try self.chargeAt(.final_material, 0, try frameWork(doc.boxes.len, doc.lines.len));
        try proof.verify(page, doc, kept.view(), options);
    }

    /// Certificate over the authoritative post-layout tape, never a
    /// viewport-visible subset or a detached re-layout.
    pub fn bindMeasured(self: *Execution, boxes: []const layout.Box, result: layout.Result) !void {
        errdefer self.abort();
        if (self.phase != .collected or self.issued == null or boxes.len != result.boxes_written) return held;
        const key_view = self.issued.?.view();
        if (boxes.len != key_view.keys.len) return held;
        try self.charge(0, boxes.len);
        var geometry = std.crypto.hash.sha2.Sha256.init(.{});
        for (boxes, key_view.keys) |box, key| {
            if (box.id != key.identity.geometry) return held;
            logicalGeometry(&geometry, box);
        }
        self.native_geometry_digest = geometry.finalResult();
        self.phase = .geometry;
    }

    pub fn bindFrame(self: *Execution, doc: anytype, opt: layout.Options) !void {
        errdefer self.abort();
        if (self.phase != .geometry) return held;
        const kept = self.issued orelse return held;
        const value = keepViewport(opt);
        try self.charge(0, try frameWork(doc.boxes.len, doc.lines.len));
        var geometry = std.crypto.hash.sha2.Sha256.init(.{});
        for (doc.boxes) |box| logicalGeometry(&geometry, box.geometry);
        if (!std.meta.eql(geometry.finalResult(), self.native_geometry_digest orelse return held)) return held;
        const digest = try checkFrame(doc, kept.view(), value);
        self.viewport = value;
        self.settled_digest = digest;
        self.phase = .frame;
    }

    pub fn beginPaint(self: *Execution, doc: anytype, opt: layout.Options) !void {
        errdefer self.abort();
        if (self.phase != .frame) return held;
        const kept = self.issued orelse return held;
        const viewport = self.viewport orelse return held;
        if (!std.meta.eql(viewport, keepViewport(opt))) return held;
        try self.charge(0, try frameWork(doc.boxes.len, doc.lines.len));
        const digest = try checkFrame(doc, kept.view(), viewport);
        if (!std.meta.eql(digest, self.settled_digest orelse return held)) return held;
        self.phase = .painting;
    }

    pub fn finish(self: *Execution) !Receipt {
        if (self.phase != .painting or (self.steps_census != null and self.final_steps == null)) return held;
        const value = if (self.issued) |*owned| reply: {
            const v: Receipt = .{
                .generation = owned.generation,
                .owners = owned.keys.len,
                .sources = owned.source_count,
                .owner_high_bytes = self.account.high_bytes,
                .charged_work = self.account.live_work,
            };
            owned.deinit();
            break :reply v;
        } else return held;
        self.issued = null;
        self.phase = .consumed;
        return value;
    }

    /// Cleanup is synchronous; callers still defer each own allocation
    /// before this step. A failed observation is not a retry capability.
    pub fn abort(self: *Execution) void {
        if (self.issued) |*owned| owned.deinit();
        self.issued = null;
        self.phase = .failed;
    }
};

fn keepViewport(o: layout.Options) Viewport {
    return .{ .width = o.width, .height = o.height, .scroll = o.scroll_y };
}

fn frameWork(owners: usize, lines: usize) !usize {
    return std.math.add(usize, std.math.mul(usize, owners, 4) catch return held, lines) catch return held;
}

fn hashInts(h: *std.crypto.hash.sha2.Sha256, words: []const u64) void {
    for (words) |v| {
        var bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &bytes, v, .little);
        h.update(&bytes);
    }
}

fn rect(h: *std.crypto.hash.sha2.Sha256, r: layout.Rect) void {
    hashInts(h, &.{ r.x, r.y, r.width, r.height });
}

fn vertical(h: *std.crypto.hash.sha2.Sha256, value: ?layout.VerticalGeometry) void {
    if (value) |v| hashInts(h, &.{ 1, v.y_64, v.height_64 }) else hashInts(h, &.{0});
}

fn logicalGeometry(h: *std.crypto.hash.sha2.Sha256, g: layout.Box) void {
    hashInts(h, &.{g.id});
    rect(h, g.rect);
    vertical(h, g.precise);
    if (g.horizontal) |value| hashInts(h, &.{ 1, value.x_px64, value.width_px64, value.content_px64 }) else hashInts(h, &.{0});
}

/// Every actual frame owner, paint rank input, and line range is consumed.
/// The source role does not rewrite the established action or focus key.
/// Fragment or generated extras need a separate, real issued membership.
fn checkFrame(doc: anytype, issued: lease.View, ap: Viewport) ![32]u8 {
    if (doc.boxes.len != issued.keys.len) return held;
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    h.update("complete-owner-frame:v1");
    hashInts(&h, &.{ issued.generation, issued.source_count, doc.boxes.len, doc.lines.len, ap.width, ap.height, ap.scroll, doc.extent.document_px, doc.extent.exact_document_64 orelse std.math.maxInt(u32), doc.extent.visible_child_overflow_end_64 orelse std.math.maxInt(u32) });
    var counted_lines: usize = 0;
    for (doc.boxes, issued.keys, 0..) |box, key, slot| {
        const expected_source: u32 = switch (key.identity.role) {
            .authored => key.identity.source,
            .generated => 0,
            .anonymous => key.identity.geometry, // Immutable legacy Frame ABI, not a new authored source.
        };
        const g = box.geometry;
        if (slot != key.slot or key.generation != issued.generation or g.id != key.identity.geometry or box.source_node != expected_source) return held;
        const lines = try doc.lineRange(slot);
        counted_lines = std.math.add(usize, counted_lines, lines.len) catch return held;
        hashInts(&h, &.{ key.slot, expected_source, g.id, @bitCast(box.paint_order), g.first_line, g.line_count, @intFromBool(g.actionable), @intFromBool(box.control), @intFromBool(box.disabled) });
        rect(&h, g.rect);
        if (g.visible) |visible| {
            hashInts(&h, &.{1});
            rect(&h, visible);
        } else hashInts(&h, &.{0});
        vertical(&h, g.precise);
        vertical(&h, g.visible_precise);
        if (g.horizontal) |value| hashInts(&h, &.{ 1, value.x_px64, value.width_px64, value.content_px64 }) else hashInts(&h, &.{0});
        for (lines) |line| {
            if (line.node_id != g.id) return held;
            hashInts(&h, &.{ line.node_id, line.byte_start, line.byte_end });
            rect(&h, line.rect);
        }
    }
    if (counted_lines != doc.lines.len) return held;
    return h.finalResult();
}

fn authored(id: *const u32) !lease.Identity {
    return .{ .source = id.*, .geometry = id.*, .role = .authored };
}

test "513 complete owners traverse native flat layout with uncropped stable order and checked bytes" {
    const store_mod = @import("render_owner_storage.zig");
    const doc_mod = @import("document_owners.zig");
    const a = std.testing.allocator;
    const count = 513;
    var attempt: Execution = .init(a, 812, .{ .bytes = 24 * 1024 * 1024, .work = 2_000_000 });
    try attempt.start();
    errdefer attempt.abort();
    const scoped = attempt.allocator();
    const Source = store_mod.Storage(u32, u8);
    var source = try Source.reserve(scoped, count, count, .{ .plan_bytes = count * @sizeOf(u32), .state_bytes = count, .total_bytes = count * (@sizeOf(u32) + 1) });
    defer source.deinit(scoped);
    @memset(source.source_states, 1);
    const blocks = try scoped.alloc(layout.Block, count);
    defer scoped.free(blocks);
    for (source.slots, blocks, 1..) |*id, *block, i| {
        id.* = @intCast(i);
        block.* = .{ .id = id.*, .text = "", .content_height = 4 };
    }
    try std.testing.expectError(error.IncompleteRenderOwnerTape, source.completeExpanded(count - 1, count, &attempt.account, 812, authored));
    var complete = try source.completeExpanded(count, count, &attempt.account, 812, authored);
    attempt.accept(complete.lease) catch |e| {
        complete.lease.deinit();
        return e;
    };

    const options: layout.Options = .{ .width = 96, .height = 96, .outer = 0, .padding = 0, .gap = 0 };
    const geometry = try scoped.alloc(layout.Box, count);
    defer scoped.free(geometry);
    var lines: [0]layout.Line = .{};
    const result = try layout.layoutFlatDocument(scoped, blocks, options, geometry, &lines, .{
        .owners = count,
        .prepared_bytes = 20 * 1024 * 1024,
        .work = 30 * 1024 * 1024,
    });
    try attempt.bindMeasured(geometry, result);
    const Row = struct { geometry: layout.Box, source_node: u32, paint_order: i64, control: bool, disabled: bool };
    const boxes = try scoped.alloc(Row, count);
    defer scoped.free(boxes);
    for (geometry, complete.source.plans, boxes) |g, source_id, *owner| owner.* = .{
        .geometry = g,
        .source_node = source_id,
        .paint_order = source_id % 11,
        .control = false,
        .disabled = false,
    };
    const Doc = doc_mod.View(Row);
    const view = try Doc.borrow(boxes, &lines, result);
    try std.testing.expectEqual(@as(?layout.Rect, null), view.boxes[count - 1].geometry.visible);
    try std.testing.expect(view.extent.document_px > options.height);
    try std.testing.expectEqual(@as(u32, count), (try view.key(count - 1)).geometry_id);
    try attempt.bindFrame(view, options);
    var wrong = options;
    wrong.scroll_y = 1;
    const keys = attempt.issued.?.view();
    // Inspect the pure admission evidence, not retry a failed attempt.
    try std.testing.expect(!std.meta.eql(attempt.settled_digest.?, try checkFrame(view, keys, keepViewport(wrong))));
    boxes[count - 1].paint_order += 1;
    try std.testing.expect(!std.meta.eql(attempt.settled_digest.?, try checkFrame(view, keys, keepViewport(options))));
    boxes[count - 1].paint_order -= 1;
    try attempt.beginPaint(view, options);
    const order = try scoped.alloc(usize, count);
    defer scoped.free(order);
    const old_order = try scoped.alloc(usize, count);
    defer scoped.free(old_order);
    const aperture = view.presentation(options);
    try attempt.charge(0, try aperture.paintOrderWork());
    try std.testing.expectEqualSlices(usize, try aperture.paintOrder(old_order), try aperture.paintOrderOwned(order));
    const proof = try attempt.finish();
    try std.testing.expectEqual(@as(usize, count), proof.owners);
}

test "owner charge diagnostics do not consume budget or confuse bytes with work" {
    var owner = Execution.init(std.testing.allocator, 3, .{ .bytes = 12, .work = 21 });
    try owner.start();
    try owner.chargeAt(.collect, 9, 15);
    const look = owner.inspectCharge(.counted_outer, 11, 6);
    try std.testing.expect(!look.byte_short and !look.work_short);
    try std.testing.expectEqual(@as(usize, 15), owner.account.live_work);
    try std.testing.expect(owner.first_charge_failure == null);
    try std.testing.expectError(error.DocumentOwnerLeaseBudget, owner.chargeAt(.counted_outer, 11, 7));
    const denied = owner.first_charge_failure.?;
    try std.testing.expect(!denied.byte_short and denied.work_short);
    try std.testing.expectEqual(ChargeStage.counted_outer, denied.stage);
    try std.testing.expectEqual(@as(usize, 21), denied.max_work);
    try std.testing.expectEqual(@as(usize, 15), owner.account.live_work);
    const rejected_bytes = owner.inspectCharge(.final_material, 13, 0);
    try std.testing.expect(rejected_bytes.byte_short and !rejected_bytes.work_short);
    try std.testing.expectEqual(@as(usize, 0), owner.account.live_bytes);
    owner.abort();
    try std.testing.expectEqual(Phase.failed, owner.phase);
}
