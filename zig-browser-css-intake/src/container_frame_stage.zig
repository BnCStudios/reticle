//! Scope-bound native container witnesses in immutable DOM preorder.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const collector = @import("container_collector.zig");
const values = @import("container_values.zig");
const raw_plan = @import("rule_plan.zig");
const linked = @import("linked_container_plan.zig");
const certified = @import("certified.zig");

pub const max_hosts = 8;

pub const BlockMeasurement = struct { content_px: u32, border_box_px: u32 };
pub const Host = struct {
    source_node: usize,
    width: layout.InlineMeasurement,
    // A definite size-contained host is independent of descendant layout.
    // An inline-size host deliberately carries no block-axis witness.
    block: ?BlockMeasurement = null,
};
pub const Receipt = struct {
    generation: u32,
    owner: u32,
    used_inline_px64: u32,
    applied: usize,
    not_matched: usize,
    compiler_sha256: [64]u8,
    linked_guard_sha256: ?[64]u8 = null,
};
const Slot = struct { identity: cascade.RuleIdentity, scopes: collector.GuardChain };

pub const Stage = struct {
    generation: u32,
    compiler_sha256: [64]u8,
    linked_guard_sha256: ?[64]u8 = null,
    rules: [cascade.max_rules]Slot = undefined,
    queries: [raw_plan.max_marks]values.Query = undefined,
    count: usize,
    hosts: [max_hosts]Host = undefined,
    host_count: usize = 0,
    applied: usize = 0,
    not_matched: usize = 0,
    margin_width_uses: usize = 0,
    fallback_small_width: ?u32 = null,

    pub noinline fn initInto(stage: *Stage, candidate: *const collector.Candidate, raw: []const u8, sheet: *const cascade.Program, generation: u32) !void {
        if (generation == 0 or candidate.generation != generation or sheet.has_generated or
            sheet.count != candidate.compiled_rule_count or candidate.guards.len > cascade.max_rules)
            return error.UnprovenContainerFrame;
        const bound = try candidate.source_plan.bind(raw);
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(candidate.compiler_input, &hash, .{});
        stage.* = .{ .generation = generation, .count = candidate.guards.len, .compiler_sha256 = std.fmt.bytesToHex(hash, .lower) };
        var previous: ?usize = null;
        var initialized_queries: std.StaticBitSet(raw_plan.max_marks) = .empty;
        for (candidate.guards, stage.rules[0..stage.count]) |guard, *slot| {
            if (!std.mem.eql(u8, &guard.stylesheet_sha256, &candidate.source_plan.sha256) or
                (previous != null and previous.? >= guard.compiled_offset)) return error.UnprovenContainerFrame;
            previous = guard.compiled_offset;
            const id = sheet.ruleIdentityAt(guard.compiled_offset) orelse return error.UnprovenContainerFrame;
            if (id.ordinal != guard.compiled_ordinal or id.layer != guard.layer_rank) return error.UnprovenContainerFrame;
            const leaf = try bound.mark(guard.original_leaf);
            const exact_scopes = try collector.guardChain(&candidate.source_plan, leaf);
            if (leaf.kind != .qualified or !std.meta.eql(leaf.whole, guard.original_rule) or
                exact_scopes.len == 0 or !std.meta.eql(exact_scopes, guard.scopes))
                return error.UnprovenContainerFrame;
            for (guard.scopes.entries()) |scope| {
                if (initialized_queries.isSet(scope)) continue;
                const condition = try bound.query(scope);
                if (condition.name != null) return error.UnprovenContainerFrame;
                stage.queries[scope] = condition;
                initialized_queries.set(scope);
            }
            slot.* = .{ .identity = id, .scopes = exact_scopes };
        }
        
    }

    pub noinline fn initLinkedInto(result: *Stage, plan: *const linked.Plan, offsets: []const certified.RetainedOffset, compiler: []const u8, sheet: *const cascade.Program, generation: u32) !void {
        if (generation == 0 or sheet.has_generated or offsets.len != plan.marks.items.len or plan.curr != null)
            return error.UnprovenContainerFrame;
        var h: std.crypto.hash.sha2.Sha256 = .init(.{});
        h.update("linked-container-snapshot/v1");
        h.update(compiler);
        result.* = .{ .generation = generation, .count = 0, .compiler_sha256 = undefined };
        var previous: ?usize = null;
        var query_count: usize = 0;
        for (plan.marks.items, offsets) |guard, mapped| {
            if (mapped.flat_offset != guard.flat) return error.UnprovenContainerFrame;
            const offset = mapped.compiled_offset orelse {
                if (mapped.compiled_ordinal != null) return error.UnprovenContainerFrame;
                continue;
            };
            const ordinal = mapped.compiled_ordinal orelse return error.UnprovenContainerFrame;
            if (offset >= compiler.len or result.count == result.rules.len or result.count == result.queries.len or
                (previous != null and previous.? >= offset)) return error.UnprovenContainerFrame;
            const id = sheet.ruleIdentityAt(offset) orelse return error.UnprovenContainerFrame;
            if (id.ordinal != ordinal or guard.count == 0 or guard.count > collector.max_guard_depth)
                return error.UnprovenContainerFrame;
            const i = result.count;
            var chain: collector.GuardChain = .{};
            for (guard.entries()) |scope| {
                if (scope.query.name != null or query_count == result.queries.len or
                    guard.leaf.end >= scope.span.end or scope.span.end > guard.source.total_len)
                    return error.UnprovenContainerFrame;
                chain.ids[chain.len] = @intCast(query_count);
                chain.len += 1;
                result.queries[query_count] = scope.query;
                query_count += 1;
            }
            result.rules[i] = .{ .identity = id, .scopes = chain };
            result.count += 1;
            previous = offset;
            h.update(&guard.source.path_sha);
            h.update(&guard.source.body_sha);
            for (guard.entries()) |scope| {
                var encoded: [16]u8 = undefined;
                std.mem.writeInt(u64, encoded[0..8], scope.span.start, .little);
                std.mem.writeInt(u64, encoded[8..16], scope.span.end, .little);
                h.update(&encoded);
            }
            for ([_]usize{ guard.source.ordinal, guard.leaf.start, guard.leaf.end, offset, ordinal }) |n| {
                var encoded: [8]u8 = undefined;
                std.mem.writeInt(u64, &encoded, n, .little);
                h.update(&encoded);
            }
        }
        result.linked_guard_sha256 = std.fmt.bytesToHex(h.finalResult(), .lower);
        var compiler_digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(compiler, &compiler_digest, .{});
        result.compiler_sha256 = std.fmt.bytesToHex(compiler_digest, .lower);
        
    }

    pub fn entries(self: *const Stage) []const Host {
        return self.hosts[0..self.host_count];
    }

    pub fn sourceHost(self: *const Stage, source_node: usize) ?Host {
        for (self.entries()) |host| if (host.source_node == source_node) return host;
        return null;
    }

    pub fn addHost(self: *Stage, host: Host) !void {
        if (self.host_count == self.hosts.len or host.width.generation != self.generation or host.width.owner_id == 0 or
            host.width.owner_id - 1 != host.source_node)
            return error.UnprovenContainerFrame;
        if (self.host_count != 0) {
            const prior = self.hosts[self.host_count - 1];
            if (prior.source_node >= host.source_node or prior.width.flow_index >= host.width.flow_index)
                return error.UnprovenContainerFrame;
        }
        self.hosts[self.host_count] = host;
        self.host_count += 1;
    }

    pub fn confirm(self: *const Stage, measurements: []const layout.InlineMeasurement) !Receipt {
        if (self.host_count == 0) {
            // An owner ID of zero names no DOM node: this proof came
            // from the fixed small viewport, never a manufactured host.
            if (self.count != 0 or self.margin_width_uses == 0) return error.UnprovenContainerFrame;
            const small = self.fallback_small_width orelse return error.UnprovenContainerFrame;
            return .{ .generation = self.generation, .owner = 0, .used_inline_px64 = small * layout.subpixels_per_px,
                .applied = 0, .not_matched = 0, .compiler_sha256 = self.compiler_sha256, .linked_guard_sha256 = self.linked_guard_sha256 };
        }
        // No selected ancestor may publish from an early sizing estimate.
        // Validate all registered hosts, including those with no leaf match.
        for (self.entries()) |host| {
            if (host.width.flow_index >= measurements.len or !host.width.confirms(measurements[host.width.flow_index]))
                return error.UnprovenContainerFrame;
        }
        // Keep the existing first-host receipt schema. Other hosts must
        // agree too even though they are not exposed in the summary fields.
        const first = self.hosts[0].width;
        return .{ .generation = self.generation, .owner = first.owner_id, .used_inline_px64 = first.content_px64, .applied = self.applied, .not_matched = self.not_matched, .compiler_sha256 = self.compiler_sha256, .linked_guard_sha256 = self.linked_guard_sha256 };
    }
};

pub const Subject = struct {
    stage: *Stage,
    eligible_host: ?Host,
    block_host: ?Host = null,
    root_font_px: ?f64,

    pub fn frontier(self: *Subject, sheet: *const cascade.Program) cascade.RuleFrontier {
        return .{ .program = sheet, .generation = self.stage.generation, .ctx = self, .state = state };
    }
    /// cqmin/cqmax compare the two axis lengths separately. They may
    /// legitimately come from different eligible ancestors.
    pub fn height(self: *const Subject, length: cascade.ContainerLength) !u32 {
        const inline_host = self.eligible_host;
        const block_host = self.block_host;
        const inline_px: ?f64 = if (inline_host) |host| measure: {
            if (host.width.generation != self.stage.generation) return error.UnprovenContainerFrame;
            break :measure @as(f64, @floatFromInt(host.width.content_px64)) / layout.subpixels_per_px;
        } else null;
        const block_px: ?f64 = if (block_host) |host| measure: {
            if (host.width.generation != self.stage.generation or host.block == null) return error.UnprovenContainerFrame;
            break :measure @floatFromInt(host.block.?.content_px);
        } else null;
        const used = switch (length.axis) {
            .inline_axis => inline_px,
            .block_axis => block_px,
            .min_axis => @min(inline_px orelse return error.UnprovenContainerFrame, block_px orelse return error.UnprovenContainerFrame),
            .max_axis => @max(inline_px orelse return error.UnprovenContainerFrame, block_px orelse return error.UnprovenContainerFrame),
        } orelse return error.UnprovenContainerFrame;
        // Restrict the existing whole-pixel preferred-height renderer.
        // Compare the mathematical result with the browser's float path
        // and refuse instead of truncating an unproved fractional result.
        const exact = used * length.units / 100;
        const rounded: f32 = @as(f32, @floatCast(used)) * @as(f32, @floatCast(length.units)) / 100;
        if (!std.math.isFinite(exact) or exact < 0 or exact > layout.max_viewport_axis or
            @trunc(exact) != exact or exact != @as(f64, rounded)) return error.UnprovenContainerFrame;
        return @intFromFloat(exact);
    }

    /// Horizontal writing-mode only. Existing independent layout witnesses
    /// prove content width, not padding/border, and remain tied to generation.
    pub fn marginForWidth(self: *Subject, units: f32, small: ?u32) !i32 {
        const width: f64 = if (self.eligible_host) |host| measured: {
            if (host.width.generation != self.stage.generation) return error.UnprovenContainerFrame;
            break :measured @as(f64, @floatFromInt(host.width.content_px64)) / layout.subpixels_per_px;
        } else @floatFromInt(small orelse return error.UnprovenContainerFrame);
        const exact = width * @as(f64, units) / 100;
        const stock: f32 = @as(f32, @floatCast(width)) * units / 100;
        // Do not silently truncate at the old physical margin interface.
        if (!std.math.isFinite(exact) or exact < 0 or exact > layout.max_viewport_axis or
            @trunc(exact) != exact or exact != @as(f64, stock)) return error.UnprovenContainerFrame;
        if (self.eligible_host == null) self.stage.fallback_small_width = small.?;
        self.stage.margin_width_uses += 1;
        return @intFromFloat(exact);
    }

    fn state(ptr: *const anyopaque, identity: cascade.RuleIdentity) cascade.RuleState {
        const self: *Subject = @ptrCast(@alignCast(@constCast(ptr)));
        for (self.stage.rules[0..self.stage.count]) |slot| {
            if (slot.identity.ordinal != identity.ordinal) continue;
            if (!std.meta.eql(slot.identity, identity)) return .unproven;
            var all_match = true;
            for (slot.scopes.entries()) |scope| {
                const query = self.stage.queries[scope];
                const host = (if (query.needsBlockAxis()) self.block_host else self.eligible_host) orelse return .unproven;
                if (host.width.generation != self.stage.generation) return .unproven;
                const width = @as(f64, @floatFromInt(host.width.content_px64)) / layout.subpixels_per_px;
                const height_px: f64 = if (host.block) |block| @floatFromInt(block.content_px) else std.math.nan(f64);
                // The selected ancestor is independently eligible for all
                // axes in this scope. A false guard never hides an unproved scope.
                const ancestor: values.Ancestor = .{
                    .containment = if (host.block != null) .size else .inline_size,
                    .content_box = .{ .width = width, .height = height_px },
                };
                switch (query.evaluate(&.{ancestor}, self.root_font_px)) {
                    .unknown => return .unproven,
                    .does_not_match => all_match = false,
                    .matches => {},
                }
            }
            // Counts remain per selector-reached leaf, not per guard.
            if (all_match) {
                self.stage.applied += 1;
                return .eligible;
            }
            self.stage.not_matched += 1;
            return .ineligible;
        }
        return .eligible;
    }
};

test "every registered source witness must match, even if the first agrees" {
    var stage: Stage = .{ .generation = 9, .compiler_sha256 = @splat('0'), .count = 0 };
    const a: layout.InlineMeasurement = .{ .generation = 9, .owner_id = 10, .flow_index = 0, .content_px64 = 160 * 64, .border_box_px64 = 160 * 64 };
    const b: layout.InlineMeasurement = .{ .generation = 9, .owner_id = 12, .flow_index = 1, .content_px64 = 80 * 64, .border_box_px64 = 90 * 64 };
    try std.testing.expectError(error.UnprovenContainerFrame, stage.addHost(.{ .source_node = 8, .width = a }));
    try stage.addHost(.{ .source_node = 9, .width = a });
    try stage.addHost(.{ .source_node = 11, .width = b });
    try std.testing.expectEqual(b, stage.sourceHost(11).?.width);
    try std.testing.expect(stage.sourceHost(10) == null);
    try std.testing.expectError(error.UnprovenContainerFrame, stage.addHost(.{ .source_node = 11, .width = b }));
    try std.testing.expectEqual(@as(usize, 2), stage.entries().len);
    try std.testing.expectError(error.UnprovenContainerFrame, stage.confirm(&.{a}));
    var shifted = b;
    shifted.content_px64 += 1;
    try std.testing.expectError(error.UnprovenContainerFrame, stage.confirm(&.{ a, shifted }));
    try std.testing.expectEqual(a.owner_id, (try stage.confirm(&.{ a, b })).owner);
}
