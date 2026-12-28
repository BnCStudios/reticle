//! HTML, "muted errors": whether an uncaught exception came from a script whose errors the page may
//! not see. As in Chrome the place that threw decides, not the scripts that called it.

const std = @import("std");
const collect = @import("collect.zig");
const origins = @import("origins.zig");
const realms = @import("../realm.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

/// An exception on its way out, and of which script the innermost code is that it left. Nothing
/// keeps the value: it is only compared, and forgotten before a collection could free it.
pub const Leaving = struct {
    val: Value,
    is_muted: bool,
    /// Null once its realm is gone.
    thrower: ?Thrower,
};

/// The script that threw something. `host` is its `Origin.host`, which means something in `realm` only.
/// The number of the realm is good until the next collection.
pub const Thrower = struct { realm: realms.Id, host: ?usize = null };

/// To be called when `Vm.thrown` leaves the code of `chunk_index` uncaught.
pub fn noteLeaving(self: *Vm, chunk_index: u32) void {
    const thrown = self.thrown orelse .undefined;
    if (self.leaving) |known| if (isSame(known.val, thrown)) return;
    const chunk = &self.chunks.items[chunk_index];
    self.leaving = .{ .val = thrown, .is_muted = chunk.origin.has_muted_errors, .thrower = .{ .realm = chunk.realm, .host = chunk.origin.host } };
}

/// Whether the page may not see `val`, which was thrown or which something was rejected with just now.
pub fn isMuted(self: *const Vm, val: Value) bool {
    if (self.leaving) |known| if (isSame(known.val, val)) return known.is_muted;
    return origins.ofNow(self).has_muted_errors;
}

/// Which script threw `val`, as far as it is known. It can be one of another realm than the current one.
pub fn throwerOf(self: *const Vm, val: Value) Thrower {
    if (self.leaving) |known| if (isSame(known.val, val)) return known.thrower orelse .{ .realm = self.realm.id };
    const frame = self.frames orelse return .{ .realm = self.realm.id };
    const chunk = &self.chunks.items[frame.chunk_index];
    return .{ .realm = chunk.realm, .host = chunk.origin.host };
}

/// The number of a realm that is gone can come back as that of another one.
pub fn forgetRealm(self: *Vm, id: realms.Id) void {
    if (self.leaving) |*known| if (known.thrower) |thrower| if (thrower.realm == id) {
        known.thrower = null;
    };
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
