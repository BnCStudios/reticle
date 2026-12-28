const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const window = @import("window.zig");

const Value = js_mod.Value;
const Bridge = bridge_mod.Bridge;

/// Whether the engine ran out of something, as opposed to a request of the page that cannot work.
/// Decided by name, so that a new limit counts without being listed here.
pub fn isEngineFailure(err: anyerror) bool {
    const name = @errorName(err);
    // CSS drops a declaration whose variables grow too much; the server decides about redirects.
    for ([_][]const u8{ "VarDepthExceeded", "VarOutputTooLarge", "TooManyRedirects" }) |page| {
        if (std.mem.eql(u8, name, page)) return false;
    }
    if (std.mem.endsWith(u8, name, "Exceeded") or std.mem.endsWith(u8, name, "TooLarge") or std.mem.startsWith(u8, name, "TooMany")) return true;
    return switch (err) {
        error.OutOfMemory, error.StackOverflow, error.StackUnderflow => true,
        else => false,
    };
}

/// Tells the window of the uncaught exception behind `error.JsException`, and logs it unless the
/// page says that it dealt with it. Of a script with muted errors the window only hears that there was
/// one. Returns every other error.
pub fn reportException(self: *Bridge, err: anyerror) !void {
    if (err != error.JsException) return err;
    const vm = &self.js.inner;
    const exception: Value = vm.thrown orelse .undefined;
    const is_muted = vm.isMuted(exception);
    // Its window can be another one, and gone after the next collection.
    const file = try self.allocator.dupe(u8, window.fileOf(self, vm.throwerOf(exception)));
    defer self.allocator.free(file);
    vm.thrown = null;
    const held = .{exception};
    const record = vm.hold(&held);
    vm.holds = &record;
    defer vm.holds = record.outer;
    const thrown = try exception.formatAlloc(self.allocator);
    defer self.allocator.free(thrown);
    const message = try std.fmt.allocPrint(self.allocator, "{s}script error: {s}", .{ if (self.main().parent == null) "" else "frame: ", thrown });
    defer self.allocator.free(message);
    // The page hears nothing of an isolated world.
    const is_handled = self.world == 0 and window.dispatchError(self, if (is_muted) null else .{ .exception = exception, .text = thrown, .file = file }) catch |failure| {
        try self.console.push(.err, message);
        return failure;
    };
    if (is_handled) return;
    try self.console.push(.err, message);
    if (self.host.exception_thrown) |tell| try tell(self.host.ctx, self, .{ .thrown = exception }, if (is_muted) null else file);
}

/// Makes the dispatch in progress fail with `err`, also when script catches the error that a
/// binding returns for it. The binding that started an inner dispatch does the same to the outer.
pub fn failDispatch(self: *Bridge, err: anyerror) anyerror {
    self.markDispatch(err);
    return err;
}

pub fn markDispatch(self: *Bridge, err: anyerror) void {
    const active = self.shared.active_event orelse return;
    if (active.event.listener_failure == null) active.event.listener_failure = err;
}

/// Fails the dispatch in progress if `err` is an engine failure. Returns `err`.
pub fn noteFailure(self: *Bridge, err: anyerror) anyerror {
    return if (isEngineFailure(err)) self.failDispatch(err) else err;
}

/// What a binding returns when the document refused a change: `fallback` if the page asked
/// for something impossible, or the error if the engine failed.
pub fn refused(self: *Bridge, err: anyerror, fallback: Value) !Value {
    return if (isEngineFailure(err)) self.failDispatch(err) else fallback;
}
