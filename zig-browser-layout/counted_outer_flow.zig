//! Transaction-only primitives for a counted outer formatting context.
//! These are layout offers, not screenshot coordinates, CSS declarations,
//! or authority for a browser-visible partial Frame.
const std = @import("std");

pub const Scope = struct {
    pub const Offer = struct {
        generation: u64,
        parent: u32,
        source: u32,
        parent_inline_64: u32,
        content_inline_64: u32,
    };
    generation: u64,
    parent: u32,
    source: u32,
    ctx: *const anyopaque,
    reflow: *const fn (*const anyopaque, Offer) ?u32,
};

pub const Budget = struct { owners: usize, bytes: usize, work: usize };
pub const Cost = struct { bytes: usize, work: usize };

/// Conservative unitless accounting for repeated sibling scans in the
/// existing two-pass outer solve. It is not elapsed time or a license to
/// process an arbitrary number of inputs outside the transaction's cap.
pub fn cost(count: usize, stride: usize, row_bytes: usize, text_bytes: usize) error{InputLimit}!Cost {
    const bytes = std.math.mul(usize, count, stride) catch return error.InputLimit;
    const repeated = std.math.mul(usize, count, count) catch return error.InputLimit;
    const steps = std.math.mul(usize, repeated, 64) catch return error.InputLimit;
    const scan = std.math.mul(usize, count, row_bytes) catch return error.InputLimit;
    const work = std.math.add(usize, steps, scan) catch return error.InputLimit;
    return .{ .bytes = bytes, .work = std.math.add(usize, work, text_bytes) catch return error.InputLimit };
}
