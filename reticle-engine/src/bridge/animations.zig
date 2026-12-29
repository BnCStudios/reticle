//! `getAnimations` of elements and documents. No style moves by itself in this engine, neither by
//! `animation` nor by `transition`, so nothing ever runs.

const members = @import("members.zig");
const Value = @import("js").Value;

pub const owner: []const members.Member = &.{members.method("getAnimations", 0, getAnimations)};

fn getAnimations(it: *members.Call) !Value {
    return .{ .array = try it.vm.heap.newArray() };
}
