//! How much of the native stack calls may take. A `Vm` can run on one thread after another, and wait in
//! the middle of a call on one while another thread runs something else, so nothing here is known once
//! and for all: the outermost call of a `Vm` notes where it is, and each thread its own highest place.

const builtin = @import("builtin");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Vm = vm_mod.Vm;

const Thread = struct {
    /// The highest place that a call came from. Stacks grow downwards.
    top: usize = 0,
};

/// Without an operating system there may be nothing that keeps one for each thread.
const own = if (builtin.os.tag == .freestanding) struct {
    var thread: Thread = .{};
} else struct {
    threadlocal var thread: Thread = .{};
};

/// How far below the highest place of its thread the outermost call of a `Vm` can be, or a call from
/// another thread than that of the calls around it, and still have all of `Limits.max_native_stack`.
const slack = 2 << 20;

/// Where the outermost call of a `Vm` is.
pub const Base = struct {
    address: usize = 0,
    thread: ?*const Thread = null,
};

/// To be called before `frames` or `call_depth` change, with the place on the native stack.
pub inline fn noteEntry(self: *Vm, address: usize) void {
    if (self.call_depth != 0 or self.frames != null) return;
    const thread = &own.thread;
    thread.top = @max(thread.top, address);
    self.native_base = .{ .address = address, .thread = thread };
}

/// Count one more level of calls that run on the native stack. The caller takes it off again.
pub inline fn deepen(self: *Vm) Error!void {
    const here = @frameAddress();
    self.noteEntry(here);
    if (self.call_depth >= self.limits.max_call_depth or !hasRoom(self, here)) {
        @branchHint(.unlikely);
        return self.throwTooDeep();
    }
    self.call_depth += 1;
}

inline fn hasRoom(self: *const Vm, here: usize) bool {
    const thread = &own.thread;
    thread.top = @max(thread.top, here);
    // From where the `Vm` was entered, so that a page gets as deep every time. That says nothing
    // about another thread, nor what a `Vm` around this one has taken.
    if (self.native_base.thread == thread and self.native_base.address -| here > self.limits.max_native_stack) return false;
    return thread.top - here <= self.limits.max_native_stack +| slack;
}
