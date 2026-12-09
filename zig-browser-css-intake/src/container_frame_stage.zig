//! Scope-bound one-host native container frame transaction.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const collector = @import("container_collector.zig");
const values = @import("container_values.zig");

pub const Host = struct { source_node: usize, width: layout.InlineMeasurement };
pub const Receipt = struct {
    generation: u32,
    owner: u32,
    used_inline_px64: u32,
    applied: usize,
    not_matched: usize,
    compiler_sha256: [64]u8,
};
const Slot = struct { identity: cascade.RuleIdentity, query: values.Query };

pub const Stage = struct {
    generation: u32,
    compiler_sha256: [64]u8,
    rules: [cascade.max_rules]Slot = undefined,
    count: usize,
    host: ?Host = null,
    applied: usize = 0,
    not_matched: usize = 0,

    pub fn init(candidate: *const collector.Candidate, raw: []const u8, sheet: *const cascade.Program, generation: u32) !Stage {
        if (generation == 0 or candidate.generation != generation or sheet.has_generated or
            sheet.count != candidate.compiled_rule_count or candidate.guards.len > cascade.max_rules)
            return error.UnprovenContainerFrame;
        const bound = try candidate.source_plan.bind(raw);
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(candidate.compiler_input, &hash, .{});
        var stage: Stage = .{ .generation = generation, .count = candidate.guards.len, .compiler_sha256 = std.fmt.bytesToHex(hash, .lower) };
        var previous: ?usize = null;
        for (candidate.guards, stage.rules[0..stage.count]) |guard, *slot| {
            if (!std.mem.eql(u8, &guard.stylesheet_sha256, &candidate.source_plan.sha256) or
                (previous != null and previous.? >= guard.compiled_offset)) return error.UnprovenContainerFrame;
            previous = guard.compiled_offset;
            const id = sheet.ruleIdentityAt(guard.compiled_offset) orelse return error.UnprovenContainerFrame;
            if (id.ordinal != guard.compiled_ordinal or id.layer != guard.layer_rank) return error.UnprovenContainerFrame;
            const condition = try bound.query(guard.scope);
            if (condition.name != null) return error.UnprovenContainerFrame;
            slot.* = .{ .identity = id, .query = condition };
        }
        return stage;
    }

    pub fn confirm(self: *const Stage, measurements: []const layout.InlineMeasurement) !Receipt {
        const host = self.host orelse return error.UnprovenContainerFrame;
        if (host.width.flow_index >= measurements.len or !host.width.confirms(measurements[host.width.flow_index]))
            return error.UnprovenContainerFrame;
        return .{ .generation = self.generation, .owner = host.width.owner_id, .used_inline_px64 = host.width.content_px64, .applied = self.applied, .not_matched = self.not_matched, .compiler_sha256 = self.compiler_sha256 };
    }
};

pub const Subject = struct {
    stage: *Stage,
    eligible_host: ?Host,
    root_font_px: ?f64,

    pub fn frontier(self: *Subject, sheet: *const cascade.Program) cascade.RuleFrontier {
        return .{ .program = sheet, .generation = self.stage.generation, .ctx = self, .state = state };
    }
    fn state(ptr: *const anyopaque, identity: cascade.RuleIdentity) cascade.RuleState {
        const self: *Subject = @ptrCast(@alignCast(@constCast(ptr)));
        for (self.stage.rules[0..self.stage.count]) |slot| {
            if (slot.identity.ordinal != identity.ordinal) continue;
            if (!std.meta.eql(slot.identity, identity)) return .unproven;
            const host = self.eligible_host orelse return .unproven;
            if (host.width.generation != self.stage.generation) return .unproven;
            const width = @as(f64, @floatFromInt(host.width.content_px64)) / layout.subpixels_per_px;
            return switch (slot.query.evaluate(&.{.{
                .containment = .inline_size,
                .content_box = .{ .width = width, .height = std.math.nan(f64) },
            }}, self.root_font_px)) {
                .unknown => .unproven,
                .matches => yes: {
                    self.stage.applied += 1;
                    break :yes .eligible;
                },
                .does_not_match => no: {
                    self.stage.not_matched += 1;
                    break :no .ineligible;
                },
            };
        }
        return .eligible;
    }
};
