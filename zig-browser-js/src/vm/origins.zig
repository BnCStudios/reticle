//! Which script or module the code that runs now belongs to.

const Origin = @import("../bytecode.zig").Origin;
const Vm = @import("../vm.zig").Vm;

pub fn ofNow(self: *const Vm) Origin {
    const frame = self.frames orelse return .{};
    return self.chunks.items[frame.chunk_index].origin;
}

/// The embedder's number for what ECMA-262 calls the active script or module: code that has none, as
/// an event handler from the markup, belongs to the script that called it.
pub fn activeHost(self: *const Vm) ?usize {
    var frame = self.frames;
    while (frame) |running| : (frame = running.outer) {
        if (self.chunks.items[running.chunk_index].origin.host) |host| return host;
    }
    return null;
}
