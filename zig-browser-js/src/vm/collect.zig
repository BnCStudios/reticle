//! Freeing what script can no longer reach, and what must be known for that.
//!
//! A collection happens only at a safe point: before a script or a microtask, at
//! the start of a function and when a loop goes round. There every running piece
//! of script has its values in a `Frame` and on the operand stack. The values that
//! native code has in its own variables cannot be seen, so there is no collection
//! while such code waits for script (`Vm.blind` counts how often), unless it says
//! what it holds:
//!
//! - `callValue` and `constructValue`: always right, but nothing is freed before
//!   they return.
//! - `callHolding`: for a native function that names every value which it uses
//!   after the call. Nothing else may be needed, neither text nor elements of a
//!   value that is not named. Not for helpers of a native function, as those do
//!   not know what their caller holds.
//! - `callVisible`: for the interpreter and for the host, when nothing at all is
//!   held that cannot be found.

const std = @import("std");
const interpreter = @import("interpreter.zig");
const trace = @import("../heap/trace.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Tracer = trace.Tracer;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// A running piece of script. Lies on the native stack.
pub const Frame = struct {
    outer: ?*const Frame,
    env: *const *value.Env,
    handlers: *const std.ArrayListUnmanaged(interpreter.TryHandler),
    this_val: Value,
    function: ?*value.JsFunction,
    chunk_index: u32,
    owner: Owner = .none,

    /// What goes on with the result of the frame.
    pub const Owner = union(enum) {
        none,
        generator: *value.JsGenerator,
        async_generator: *value.JsAsyncGenerator,
        async_function: *value.AsyncFrame,
    };
};

/// Values that native code has while script runs. Lies on the native stack.
pub const Hold = struct {
    outer: ?*const Hold,
    held: *const anyopaque,
    visit: *const fn (*const anyopaque, *Tracer) void,
};

/// What an embedder keeps outside the heap.
pub const Host = struct {
    ctx: *anyopaque,
    /// Visits every value that is needed whatever else is.
    roots: *const fn (ctx: *anyopaque, tracer: *Tracer) void,
    /// Visits values that are needed because of what was reached since; called
    /// until it returns false, as nothing was new.
    extend: ?*const fn (ctx: *anyopaque, tracer: *Tracer) bool = null,
    /// Forgets everything that was not reached. It is freed right after this.
    forget: ?*const fn (ctx: *anyopaque, tracer: *const Tracer) void = null,
    /// Makes the value of a place that holds `lazy.Id.host`. Runs no script and adds no globals.
    make: ?*const fn (ctx: *anyopaque, name: []const u8) Error!Value = null,
    /// Makes the getter and the setter of a place of `holder` with `lazy.Id.host_accessor`, as `make` does.
    make_accessor: ?*const fn (ctx: *anyopaque, holder: *const value.JsObject, name: []const u8) Error![2]Value = null,
    /// Completes an error whose name is that of no standard class.
    dress_error: ?*const fn (ctx: *anyopaque, err: *value.JsError) Error!void = null,
};

/// Keep what `held` points to, a value or a struct or list of them. The record counts
/// from when it is put in `vm.holds` until its `outer` is put back.
pub fn hold(self: *Vm, held: anytype) Hold {
    return .{ .outer = self.holds, .held = @ptrCast(held), .visit = struct {
        fn call(ptr: *const anyopaque, tracer: *Tracer) void {
            const typed: *const @typeInfo(@TypeOf(held)).pointer.child = @ptrCast(@alignCast(ptr));
            tracer.visit(typed.*);
        }
    }.call };
}

/// Call script from a native function that uses nothing after it but `held`, a
/// tuple of values, pointers to heap objects and lists. See the top of this file.
pub fn callHolding(self: *Vm, held: anytype, callee: Value, this_val: Value, args: []const Value) Error!Value {
    const record = self.hold(&held);
    self.holds = &record;
    defer self.holds = record.outer;
    // The count for the native function itself.
    self.blind -= 1;
    defer self.blind += 1;
    return try self.callVisible(callee, this_val, args);
}

/// Something that stays until the current script and its microtasks are done, as
/// the target of a WeakRef does once script has seen it.
pub fn keepDuringJob(self: *Vm, val: Value) Error!void {
    try self.kept_during_job.append(self.backing, val);
}

/// To be called wherever a collection is possible.
pub inline fn safePoint(self: *Vm) void {
    if (self.heap.isDue() and self.blind == 0) {
        @branchHint(.unlikely);
        collect(self);
    }
}

/// Free everything that cannot be reached. Only for a safe point.
pub noinline fn collect(self: *Vm) void {
    std.debug.assert(self.blind == 0);
    var tracer: Tracer = .{ .allocator = self.backing, .cells = self.heap.cells, .units = &self.units, .chunks = self.chunks.items };
    defer tracer.deinit();
    // These hold nothing but room for variables.
    self.spare_frames.clearRetainingCapacity();
    visitRoots(self, &tracer);
    reachAll(self, &tracer);
    if (tracer.failed) {
        self.heap.cells.clearMarks();
        self.units.sweep(&self.chunks, false);
        return self.heap.notePutOff();
    }
    forgetDead(self, &tracer);
    if (self.host) |host| if (host.forget) |forget| forget(host.ctx, &tracer);
    self.units.sweep(&self.chunks, true);
    self.heap.cells.sweep(self.heap.limits.stress);
    self.heap.noteCollected(tracer.objects, tracer.string_bytes, tracer.buffer_bytes);
    self.noteCollection(tracer.objects);
    // These can make new objects, which nothing holds yet.
    self.blind += 1;
    defer self.blind -= 1;
    for (tracer.observers.items) |held| held.kind.collected.?(held.data, self);
}

/// Fields of `Vm` that are visited in a way of their own or lead to no value.
const special_fields = .{ "backing", "limits", "heap", "chunks", "units", "console_buf", "template_cache", "array_string_frame", "frames", "holds", "host", "module_loader", "code_policy" };

fn visitRoots(self: *Vm, tracer: *Tracer) void {
    @setEvalBranchQuota(100_000);
    inline for (comptime std.meta.fieldNames(Vm)) |name| {
        const is_special = comptime for (special_fields) |special| {
            if (std.mem.eql(u8, name, special)) break true;
        } else false;
        if (!is_special) tracer.visit(@field(self, name));
    }
    tracer.visit(.{ self.heap.empty, self.heap.chars });
    var frame = self.frames;
    while (frame) |f| : (frame = f.outer) {
        tracer.visit(.{ f.env.*, f.handlers.*, f.this_val, f.function, f.owner });
        tracer.useCode(f.chunk_index);
    }
    var record = self.holds;
    while (record) |r| : (record = r.outer) r.visit(r.held, tracer);
    if (self.host) |host| host.roots(host.ctx, tracer);
}

fn reachAll(self: *Vm, tracer: *Tracer) void {
    while (true) {
        tracer.drain();
        if (tracer.failed) return;
        // The arrays of a template live as long as its code.
        var found = false;
        var it = self.template_cache.iterator();
        while (it.next()) |entry| {
            if (!tracer.isLiveAt(@intFromPtr(entry.key_ptr.*)) or tracer.isLive(entry.value_ptr.*)) continue;
            tracer.visit(entry.value_ptr.*);
            found = true;
        }
        if (self.host) |host| if (host.extend) |extend| {
            found = extend(host.ctx, tracer) or found;
        };
        if (!found) return;
    }
}

/// Take what is not reached out of everything that does not keep it alive.
fn forgetDead(self: *Vm, tracer: *const Tracer) void {
    for (&self.heap.growing) |*growing| {
        if (growing.text.len > 0 and !tracer.isLiveAt(@intFromPtr(growing.text.ptr))) growing.* = .{};
    }
    for (tracer.weak_maps.items) |map| {
        var kept: usize = 0;
        for (map.entries.items) |entry| {
            if (!tracer.isLive(entry.key)) continue;
            map.entries.items[kept] = entry;
            kept += 1;
        }
        map.entries.items.len = kept;
    }
    for (tracer.weak_sets.items) |set| {
        var kept: usize = 0;
        for (set.items.items) |item| {
            if (!tracer.isLive(item)) continue;
            set.items.items[kept] = item;
            kept += 1;
        }
        set.items.items.len = kept;
    }
    for (tracer.weak_refs.items) |weak| {
        if (weak.target) |target| if (!tracer.isLive(target)) {
            weak.target = null;
        };
    }
    while (true) {
        var it = self.template_cache.iterator();
        const dead = while (it.next()) |entry| {
            // Script can still have the array, but other code can take the place of its own.
            if (!tracer.isLiveAt(@intFromPtr(entry.key_ptr.*))) break entry.key_ptr.*;
        } else break;
        _ = self.template_cache.remove(dead);
    }
}
