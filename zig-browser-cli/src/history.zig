//! The history of a page for its clients. An entry is known by its place.

const std = @import("std");
const Passed = @import("worker.zig").Passed;
const ServedPage = @import("served_page.zig").ServedPage;

const Entry = struct {
    id: usize,
    url: []const u8,
    userTypedURL: []const u8,
    title: []const u8 = "",
    transitionType: []const u8 = "typed",
};

pub fn get(page: *ServedPage, passed: *const Passed) anyerror!void {
    const gpa = page.worker.gpa;
    const state = page.page.engine.state;
    // The empty page of the start is not in the history of the engine.
    const first: [1]Entry = .{.{ .id = 0, .url = state.current_url, .userTypedURL = state.current_url }};
    const index = state.history_index orelse return page.answer(passed, .{ .currentIndex = 0, .entries = &first });
    const entries = try gpa.alloc(Entry, state.history.items.len);
    defer gpa.free(entries);
    for (state.history.items, entries, 0..) |*item, *entry, i| entry.* = .{ .id = i, .url = item.url, .userTypedURL = item.url };
    page.answer(passed, .{ .currentIndex = index, .entries = entries });
}

pub fn goTo(page: *ServedPage, passed: *const Passed) anyerror!void {
    const Params = struct { entryId: usize };
    const parsed = std.json.parseFromSlice(Params, page.worker.gpa, passed.message.params, .{ .ignore_unknown_fields = true }) catch |err| {
        if (err == error.OutOfMemory) return err;
        return page.fail(passed, .invalid_params, "entryId: a number is required");
    };
    defer parsed.deinit();
    const engine = &page.page.engine;
    const wanted = parsed.value.entryId;
    const index = engine.state.history_index orelse 0;
    if (wanted >= @max(engine.state.history.items.len, 1)) return page.fail(passed, .invalid_params, "No entry with passed id");
    page.answer(passed, struct {}{});
    if (wanted == index) return;
    _ = try page.page.go(@intCast(@as(i64, @intCast(wanted)) - @as(i64, @intCast(index))));
}
