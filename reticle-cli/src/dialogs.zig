//! Dialogs of a page: the script waits until a client answers `Page.handleJavaScriptDialog`, or until the
//! last one that hears of dialogs is gone.

const std = @import("std");
const engine_mod = @import("engine");
const served_page = @import("served_page.zig");
const Passed = @import("worker.zig").Passed;

const Answer = engine_mod.dialogs.Answer;
const ServedPage = served_page.ServedPage;

/// One that is there now.
pub const Showing = struct { answer: ?Answer = null };

/// For `host.PageOptions.dialogs`. The clients have an event about the dialog.
pub fn wait(ctx: *anyopaque, kind: engine_mod.dialogs.Kind) anyerror!Answer {
    const page: *ServedPage = @ptrCast(@alignCast(ctx));
    var showing: Showing = .{};
    page.dialog = &showing;
    defer page.dialog = null;
    errdefer if (showing.answer) |answer| answer.deinit(page.worker.gpa);
    _ = try page.worker.wait(page, .dialog);
    // With nobody to ask, a page is left as if there had been nobody from the start.
    return showing.answer orelse .{ .is_accepted = kind == .beforeunload and !page.hasListener() };
}

/// `Page.handleJavaScriptDialog`
pub fn handle(page: *ServedPage, passed: *const Passed) anyerror!void {
    const gpa = page.worker.gpa;
    const Params = struct { accept: bool, promptText: ?[]const u8 = null };
    const parsed = std.json.parseFromSlice(Params, gpa, passed.message.params, .{ .ignore_unknown_fields = true }) catch |err| {
        if (err == error.OutOfMemory) return err;
        return page.fail(passed, .invalid_params, "accept: a boolean is required");
    };
    defer parsed.deinit();
    const showing = page.dialog orelse return page.fail(passed, .invalid_params, "No dialog is showing");
    if (showing.answer != null) return page.fail(passed, .invalid_params, "No dialog is showing");
    showing.answer = .{
        .is_accepted = parsed.value.accept,
        .text = if (parsed.value.promptText) |text| try gpa.dupe(u8, text) else null,
    };
    page.worker.callUp(page.wait.?);
    page.answer(passed, struct {}{});
}
