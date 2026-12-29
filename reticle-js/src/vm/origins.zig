//! Which script or module the code that runs now belongs to.

const vm_mod = @import("../vm.zig");
const Origin = @import("../bytecode.zig").Origin;
const Vm = vm_mod.Vm;

pub fn ofNow(self: *const Vm) Origin {
    const frame = self.frames orelse return .{};
    return self.chunks.items[frame.chunk_index].origin;
}

/// The embedder's number for what ECMA-262 calls the active script or module: code that has none, as
/// an event handler from the markup, belongs to the script that called it, if that is one of the same
/// realm. A number means something in one realm only: for a script of another one, which is there when
/// it calls `eval` or `Function` of this one, the embedder gives another number.
pub fn activeHost(self: *Vm) vm_mod.Error!?usize {
    var frame = self.frames;
    const first = self.chunks.items[(frame orelse return null).chunk_index].realm;
    while (frame) |running| : (frame = running.outer) {
        const chunk = &self.chunks.items[running.chunk_index];
        if (chunk.realm != first) return null;
        const host = chunk.origin.host orelse continue;
        if (first == self.realm.id) return host;
        const loader = self.realm.module_loader orelse return null;
        const its = self.realmAt(first).module_loader orelse return null;
        return try (loader.adopt orelse return null)(loader.ctx, its.ctx, host);
    }
    return null;
}
