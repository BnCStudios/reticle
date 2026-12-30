//! The choices the server can make for a page without a desktop.
const std = @import("std");
const engine = @import("engine").engine;
const served = @import("served_page.zig");
const Passed = @import("worker.zig").Passed;
const Page = served.ServedPage;

pub const Position = struct {
    latitude: f64,
    longitude: f64,
    accuracy: f64,
    altitude: ?f64,
    altitude_accuracy: ?f64,
    heading: ?f64,
    speed: ?f64,
};

pub fn number(params: std.json.ObjectMap, key: []const u8) !?f64 {
    const value = params.get(key) orelse return null;
    const n: f64 = switch (value) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => return error.InvalidParams,
    };
    return if (std.math.isFinite(n)) n else error.InvalidParams;
}

fn position(params: std.json.ObjectMap) !?Position {
    const lat = try number(params, "latitude");
    const lon = try number(params, "longitude");
    const accuracy = try number(params, "accuracy");
    const altitude = try number(params, "altitude");
    const vertical = try number(params, "altitudeAccuracy");
    const heading = try number(params, "heading");
    const speed = try number(params, "speed");
    if (@abs(lat orelse 0) > 90 or @abs(lon orelse 0) > 180 or (accuracy orelse 0) < 0 or
        (vertical orelse 0) < 0 or (speed orelse 0) < 0 or (heading orelse 0) < 0 or (heading orelse 0) >= 360)
        return error.InvalidParams;
    // Omitting any of the three required coordinates simulates an unavailable position.
    return .{
        .latitude = lat orelse return null,
        .longitude = lon orelse return null,
        .accuracy = accuracy orelse return null,
        .altitude = altitude,
        .altitude_accuracy = vertical,
        .heading = heading,
        .speed = speed,
    };
}

pub fn geolocation(page: *Page, passed: *const Passed) !void {
    const parsed = try parameters(page, passed);
    defer parsed.deinit();
    const attached = page.find(passed.client, passed.session).?;
    // The position belongs to the session. It does not give a site permission to read it.
    attached.position = try position(parsed.value.object);
    page.answer(passed, struct {}{});
}

pub fn chooser(page: *Page, passed: *const Passed) !void {
    const parsed = try parameters(page, passed);
    defer parsed.deinit();
    const enabled = parsed.value.object.get("enabled") orelse return error.InvalidParams;
    if (enabled != .bool) return error.InvalidParams;
    if (parsed.value.object.get("cancel")) |cancel| {
        if (cancel != .bool) return error.InvalidParams;
        if (cancel.bool) return page.fail(passed, .server_error, "Automatic cancellation is not supported");
    }
    page.find(passed.client, passed.session).?.intercept_chooser = enabled.bool;
    page.answer(passed, struct {}{});
}

pub fn parameters(page: *Page, passed: *const Passed) !std.json.Parsed(std.json.Value) {
    return std.json.parseFromSlice(std.json.Value, page.worker.gpa, passed.message.params, .{}) catch |err|
        return if (err == error.OutOfMemory) err else error.InvalidParams;
}

pub fn locale(page: *Page, passed: *const Passed) !void {
    const parsed = try parameters(page, passed);
    defer parsed.deinit();
    // The date and number formatters have just one locale. A reset selects it too.
    if (parsed.value.object.get("locale")) |value| {
        if (value != .string) return error.InvalidParams;
        const name = value.string;
        if (name.len != 0 and !std.ascii.eqlIgnoreCase(name, "en_US") and !std.ascii.eqlIgnoreCase(name, "en-US"))
            return page.fail(passed, .server_error, "Only the en_US locale is supported");
    }
    page.answer(passed, struct {}{});
}

/// The VM uses a fixed offset. Sample Central European summer time at the time
/// of the command, from 01:00 UTC on the last Sunday in March to that in October.
fn centralEurope(epoch_ms: i64) i16 {
    const time: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(std.math.clamp(epoch_ms, 0, 253402300799999), 1000)) };
    const day = time.getEpochDay();
    const date = day.calculateYearDay().calculateMonthDay();
    const month = date.month.numeric();
    if (month < 3 or month > 10) return 60;
    if (month > 3 and month < 10) return 120;
    const weekday = (day.day + 4) % 7;
    const after = date.day_index >= 24 + weekday and (weekday != 0 or time.getDaySeconds().secs >= 3600);
    return if ((month == 3) == after) 120 else 60;
}

pub fn timezone(page: *Page, passed: *const Passed) !void {
    const parsed = try parameters(page, passed);
    defer parsed.deinit();
    const value = parsed.value.object.get("timezoneId") orelse return error.InvalidParams;
    if (value != .string) return error.InvalidParams;
    const name = value.string;
    const attached = page.find(passed.client, passed.session).?;
    if (name.len == 0) {
        restoreZone(page, attached);
    } else {
        const Zone = engine.TimeZone;
        const zone: Zone = if (std.mem.eql(u8, name, "UTC") or std.mem.eql(u8, name, "Etc/UTC") or std.mem.eql(u8, name, "GMT"))
            .{}
        else if (std.mem.eql(u8, name, "Asia/Tokyo"))
            .{ .name = "Asia/Tokyo", .offset_minutes = 540 }
        else if (std.mem.eql(u8, name, "Asia/Kolkata"))
            .{ .name = "Asia/Kolkata", .offset_minutes = 330 }
        else for ([_][]const u8{ "Europe/Paris", "Europe/Berlin", "Europe/Rome", "Europe/Madrid", "Europe/Amsterdam" }) |id| {
            if (std.mem.eql(u8, name, id)) break .{ .name = id, .offset_minutes = centralEurope(page.page.engine.epochMs()) };
        } else return page.fail(passed, .invalid_params, "Unknown or unsupported timezoneId");
        for (page.attached.items) |*other| {
            if (other != attached and other.original_zone != null) return page.fail(passed, .server_error, "Another session controls the time zone");
        }
        if (attached.original_zone == null) attached.original_zone = page.page.engine.state.options.time_zone;
        applyZone(page, zone);
    }
    page.answer(passed, struct {}{});
}

pub fn restoreZone(page: *Page, attached: *served.Attached) void {
    applyZone(page, attached.original_zone orelse return);
    attached.original_zone = null;
}

fn applyZone(page: *Page, zone: engine.TimeZone) void {
    var worlds = page.page.engine.state.bridge.shared.everyWorld();
    while (worlds.next()) |bridge| {
        engine.EngineState.of(bridge).options.time_zone = zone;
        bridge.js.inner.limits.time_zone = zone;
    }
}

test "position rejects out of range coordinates" {
    for ([_][]const u8{
        "{\"latitude\":90.01}", "{\"longitude\":-181}", "{\"accuracy\":-1}",
        "{\"speed\":-1}",       "{\"heading\":360}",    "{\"latitude\":\"1\"}",
    }) |text| {
        const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, text, .{});
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidParams, position(parsed.value.object));
    }
}

test "position needs all three values" {
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, "{\"latitude\":-90,\"longitude\":180,\"accuracy\":0}", .{});
    defer parsed.deinit();
    var obj = parsed.value.object;
    try std.testing.expectEqual(@as(f64, 180), (try position(obj)).?.longitude);
    _ = obj.swapRemove("accuracy");
    try std.testing.expectEqual(null, try position(obj));
}

test "Central European offset changes at 01 UTC on the last Sunday" {
    // March 31 and October 27, 2024.
    try std.testing.expectEqual(60, centralEurope(1711846799999));
    try std.testing.expectEqual(120, centralEurope(1711846800000));
    try std.testing.expectEqual(120, centralEurope(1729990799999));
    try std.testing.expectEqual(60, centralEurope(1729990800000));
}
