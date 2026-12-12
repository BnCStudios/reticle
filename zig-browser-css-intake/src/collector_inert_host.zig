//! Scope-owned metadata/template/canvas probes for the native initial collector.
//! Their generated cascade scratch never inflates the ordinary collector ABI.
const std = @import("std");
const cascade = @import("cascade");

pub const Role = enum { parser_live_metadata, disconnected_template, passive_canvas };

pub fn Probe(comptime P: type) type {
    return struct {
        const Context = P.Context;
        const Generated = P.Generated;
        const empty_generated: Generated = .{};

        /// True only for a proved inert canvas principal. Metadata/template
        /// checks must still continue through the existing inert/tag logic.
        pub noinline fn isInertCanvas(ctx: *const Context, role: Role, node: usize, inherited: *const cascade.Computed, flex_item: bool, grid_item: bool) !bool {
            // This scope is reached only by an actual metadata, template
            // or canvas source. Exactly one temporary packet, never retained
            // by a plan or state and freed on successful and failed exits.
            const transient = try ctx.allocator.create(Generated);
            defer ctx.allocator.destroy(transient);
            @memcpy(std.mem.asBytes(transient), std.mem.asBytes(&empty_generated));
            const prepared = ctx.prepared;
            const settled = try P.compute(prepared.sheet, ctx.doc, prepared.indexes, node, inherited.*, ctx.variable_storage.allocator(), ctx.allocator, prepared.implied_shell, transient, if (role == .parser_live_metadata) null else ctx.container_stage);
            return switch (role) {
                .parser_live_metadata => if ((settled.style.display orelse .none) != .none or transient.active() or transient.first_letter != null)
                    error.UnsupportedParserLiveMetadataDisplay
                else
                    false,
                .disconnected_template => if ((settled.style.display orelse .none) != .none or transient.active())
                    P.block_document(ctx.receipt orelse return error.UncertifiedStylesheet)
                else
                    false,
                .passive_canvas => if (ctx.container_stage != null or flex_item or grid_item or
                    !P.empty_canvas(ctx.doc, node, settled.style, transient.*))
                    error.UnsupportedCanvasFallbackScope
                else
                    true,
            };
        }
    };
}
