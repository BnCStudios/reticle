//! What the scaling benchmark measures: each case at growing sizes. build.zig reads this too and
//! gives every point a process of its own, so it must not import other packages.

const std = @import("std");

pub const Tier = enum {
    small,
    normal,
    max_cap,
    absurd,

    pub fn label(self: Tier) []const u8 {
        return switch (self) {
            .small => "Small",
            .normal => "Normal",
            .max_cap => "Max-Cap",
            .absurd => "ABSURD",
        };
    }
};

/// The points of a case are for one input that grows, so their times can be compared.
pub const Case = struct {
    /// Subsystem and name.
    id: []const u8,
    /// What `n` counts.
    unit: []const u8,
    points: []const Point,

    pub fn subsystem(self: Case) []const u8 {
        return self.id[0..std.mem.indexOfScalar(u8, self.id, '/').?];
    }

    pub fn name(self: Case) []const u8 {
        return self.id[self.subsystem().len + 1 ..];
    }
};

pub const Point = struct { tier: Tier, n: u64 };

/// One size for each of the first three tiers, and the sizes that are out of proportion.
fn sizes(comptime small: u64, comptime normal: u64, comptime max_cap: u64, comptime absurd: []const u64) []const Point {
    return comptime points: {
        var out: [3 + absurd.len]Point = undefined;
        out[0..3].* = .{ .{ .tier = .small, .n = small }, .{ .tier = .normal, .n = normal }, .{ .tier = .max_cap, .n = max_cap } };
        for (absurd, out[3..]) |n, *point| point.* = .{ .tier = .absurd, .n = n };
        const list = out;
        break :points &list;
    };
}

const mib = 1 << 20;
const vga = 800 * 600;
const full_hd = 1920 * 1080;
const nodes = sizes(100, 4_000, 25_000, &.{50_000});
const depths = sizes(8, 32, 120, &.{500});
const image_pixels = sizes(128 * 128, 1024 * 1024, 4096 * 4096, &.{8192 * 8192});

pub const cases = [_]Case{
    .{ .id = "media/png", .unit = "pixels", .points = image_pixels },
    .{ .id = "media/jpeg", .unit = "pixels", .points = image_pixels },
    .{ .id = "media/jpeg-eighth", .unit = "pixels", .points = image_pixels },
    .{ .id = "media/png-zero-bomb", .unit = "pixels", .points = sizes(128 * 128, 1024 * 1024, 2048 * 2048, &.{4096 * 4096}) },
    .{ .id = "media/png-overlong-stream", .unit = "inflated bytes", .points = sizes(1 * mib, 16 * mib, 128 * mib, &.{1024 * mib}) },
    .{ .id = "media/data-uri", .unit = "decoded bytes", .points = sizes(64 << 10, 1 * mib, 16 * mib, &.{16 * mib + 1}) },
    .{ .id = "media/header-fuzz", .unit = "headers", .points = sizes(1_000, 10_000, 100_000, &.{500_000}) },
    .{ .id = "media/png-chunk-flood", .unit = "chunks", .points = sizes(100, 1_000, 4_000, &.{1_000_000}) },

    .{ .id = "html/document", .unit = "bytes", .points = sizes(1 << 10, 100 << 10, 4 * mib, &.{16 * mib}) },
    .{ .id = "html/text-merge", .unit = "x</z>", .points = sizes(1_000, 5_000, 20_000, &.{ 50_000, 100_000, 250_000 }) },
    .{ .id = "html/adoption-deep", .unit = "<b><i>", .points = sizes(10, 60, 120, &.{5_000}) },
    .{ .id = "html/adoption-flat", .unit = "<b><i>x</b></i>", .points = sizes(100, 1_000, 10_000, &.{50_000}) },
    .{ .id = "html/formatting-rebuild", .unit = "paragraphs", .points = sizes(100, 1_000, 10_000, &.{50_000}) },
    .{ .id = "html/entities", .unit = "references", .points = sizes(1_000, 10_000, 50_000, &.{100_000}) },
    .{ .id = "html/nul-script", .unit = "bytes", .points = sizes(1 << 10, 100 << 10, 4 * mib, &.{5_592_405}) },
    .{ .id = "html/nul-rawtext", .unit = "bytes", .points = sizes(1 << 10, 100 << 10, 4 * mib, &.{5_592_405}) },
    .{ .id = "html/input-cap", .unit = "bytes", .points = sizes(1 << 10, 1 * mib, 16 * mib, &.{16 * mib + 1}) },

    .{ .id = "css/simple-rules", .unit = "rules", .points = sizes(50, 2_000, 20_000, &.{50_000}) },
    .{ .id = "css/complex-selectors", .unit = "rules", .points = sizes(50, 2_000, 20_000, &.{50_000}) },
    .{ .id = "css/root-properties", .unit = "properties", .points = sizes(100, 1_000, 4_000, &.{10_000}) },
    .{ .id = "css/var-chain", .unit = "depth", .points = sizes(4, 8, 16, &.{200}) },
    .{ .id = "css/var-cycle", .unit = "length", .points = sizes(4, 8, 16, &.{200}) },
    .{ .id = "css/var-fan-out", .unit = "depth", .points = sizes(2, 4, 6, &.{ 8, 12, 15 }) },
    .{ .id = "css/nested-media", .unit = "depth", .points = sizes(2, 4, 100, &.{1_000}) },
    .{ .id = "css/nested-calc", .unit = "depth", .points = sizes(4, 15, 100, &.{1_000}) },

    .{ .id = "layout/solve", .unit = "nodes", .points = nodes },
    .{ .id = "layout/nested-flex", .unit = "depth", .points = depths },
    .{ .id = "layout/nested-grid", .unit = "depth", .points = depths },
    .{ .id = "layout/nested-table", .unit = "depth", .points = depths },
    .{ .id = "render/page", .unit = "nodes", .points = nodes },
    .{ .id = "render/layers", .unit = "layers", .points = sizes(20, 200, 1_000, &.{2_000}) },
    .{ .id = "render/viewport", .unit = "pixels", .points = sizes(vga, full_hd, 4096 * 2160, &.{4096 * 4096}) },
    .{ .id = "engine/page", .unit = "nodes", .points = nodes },

    .{ .id = "js/objects", .unit = "objects", .points = sizes(1_000, 20_000, 500_000, &.{1_000_000}) },
    .{ .id = "js/strings", .unit = "strings", .points = sizes(1_000, 100_000, 500_000, &.{1_000_000}) },
    .{ .id = "js/array-ops", .unit = "elements", .points = sizes(1_000, 100_000, 1_000_000, &.{4_000_000}) },
    .{ .id = "js/json", .unit = "bytes", .points = sizes(1 << 10, 100 << 10, 2_000_000, &.{10_000_000}) },
    .{ .id = "js/json-depth", .unit = "depth", .points = sizes(8, 32, 60, &.{100_000}) },
    .{ .id = "js/redos", .unit = "characters", .points = sizes(10, 16, 22, &.{100_000}) },
    .{ .id = "js/closures", .unit = "closures", .points = sizes(1_000, 20_000, 50_000, &.{100_000}) },
    .{ .id = "js/map-set-churn", .unit = "entries", .points = sizes(1_000, 20_000, 50_000, &.{100_000}) },
    .{ .id = "js/infinite-loop", .unit = "instructions", .points = sizes(500_000, 5_000_000, 20_000_000, &.{50_000_000}) },
};

pub fn find(id: []const u8) ?*const Case {
    for (&cases) |*case| if (std.mem.eql(u8, case.id, id)) return case;
    return null;
}
