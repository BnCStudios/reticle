//! HTML, "muted errors": whether an uncaught exception came from a script whose errors the page may
//! not see. As in Chrome the place that threw decides, not the scripts that called it.

const std = @import("std");
const collect = @import("collect.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

/// An exception on its way out, and whether the innermost script that it left has muted errors. Nothing
/// keeps the value: it is only compared, and forgotten before a collection could free it.
pub const Leaving = struct { val: Value, is_muted: bool };

/// To be called when `Vm.thrown` leaves the code of `chunk_index` uncaught.
pub fn noteLeaving(self: *Vm, chunk_index: u32) void {
    const thrown = self.thrown orelse .undefined;
    if (self.leaving) |known| if (isSame(known.val, thrown)) return;
    self.leaving = .{ .val = thrown, .is_muted = self.chunks.items[chunk_index].has_muted_errors };
}

/// Whether the script that runs now has muted errors.
pub fn isMutedNow(self: *const Vm) bool {
    const frame = self.frames orelse return false;
    return self.chunks.items[frame.chunk_index].has_muted_errors;
}

/// Whether the page may not see `val`, which was thrown or which something was rejected with just now.
pub fn isMuted(self: *const Vm, val: Value) bool {
    if (self.leaving) |known| if (isSame(known.val, val)) return known.is_muted;
    return isMutedNow(self);
}

/// An exception that nobody holds can go in a collection, and its address come back as another one.
pub fn forgetFreed(self: *Vm) void {
    const known = self.leaving orelse return;
    const thrown = self.thrown orelse return forget(self);
    if (!isSame(known.val, thrown)) forget(self);
}

fn isSame(a: Value, b: Value) bool {
    if (a == .number and b == .number) return @as(u64, @bitCast(a.number)) == @as(u64, @bitCast(b.number));
    return std.meta.eql(a, b);
}

pub fn forget(self: *Vm) void {
    self.leaving = null;
}
