//! Turns what happened into one outcome, following INTERPRETING.md.

const std = @import("std");
const meta = @import("meta.zig");
const wire = @import("wire.zig");
const syntax = @import("syntax.zig");

pub const Outcome = enum { pass, fail, unsupported, timeout, crash };

pub const Verdict = struct {
    outcome: Outcome,
    /// Empty only for a pass.
    reason: []const u8 = "",
};

pub const Observation = union(enum) {
    /// The host cannot run this file on this target.
    unsupported: []const u8,
    timeout: []const u8,
    crash: []const u8,
    response: wire.Response,
};

/// True for the messages that end an async test.
pub fn isFinal(text: []const u8) bool {
    return std.mem.eql(u8, text, complete) or std.mem.startsWith(u8, text, failure);
}

const complete = "Test262:AsyncTestComplete";
const failure = "Test262:AsyncTestFailure:";

/// `absent` is a syntax family that the file uses and the target cannot parse
/// in a valid program. The target would reject the file whether or not it knew
/// the error that the file is about, so its SyntaxError proves nothing.
pub fn judge(arena: std.mem.Allocator, m: *const meta.Meta, absent: ?*const syntax.Family, observation: Observation) !Verdict {
    const response = switch (observation) {
        .unsupported => |reason| return .{ .outcome = .unsupported, .reason = reason },
        .timeout => |reason| return .{ .outcome = .timeout, .reason = reason },
        .crash => |reason| return .{ .outcome = .crash, .reason = reason },
        .response => |r| r,
    };
    switch (response.result) {
        .refused => |r| {
            if (r.stage == .harness) return fail(arena, "harness {s}: {s}", .{ r.file, r.reason });
            return fail(arena, "{t}: engine error {s}", .{ r.stage, r.reason });
        },
        .thrown => |t| return judgeThrown(arena, m, absent, t),
        .completed => {},
    }
    if (m.negative) |n| return fail(arena, "expected {s} in phase {t}, but the file completed", .{ n.type, n.phase });
    if (!m.has(.async)) return .{ .outcome = .pass };

    var completed = false;
    for (response.prints) |text| {
        if (std.mem.startsWith(u8, text, failure)) return fail(arena, "async: {s}", .{std.mem.trim(u8, text[failure.len..], " ")});
        if (std.mem.eql(u8, text, complete)) completed = true;
    }
    if (completed) return .{ .outcome = .pass };
    return .{ .outcome = .fail, .reason = "async: the file finished without reporting completion" };
}

fn judgeThrown(arena: std.mem.Allocator, m: *const meta.Meta, absent: ?*const syntax.Family, t: wire.Thrown) !Verdict {
    const name = t.type orelse "exception of a type the engine does not expose";
    if (t.stage == .harness) return fail(arena, "harness {s}: {s}: {s}", .{ t.file, name, t.message });
    const n = m.negative orelse return fail(arena, "{t}: {s}: {s}", .{ t.stage, name, t.message });
    const expected: wire.Stage = switch (n.phase) {
        .parse => .parse,
        .resolution => .resolution,
        .runtime => .runtime,
    };
    if (t.stage == expected) {
        const actual = t.type orelse return .{
            .outcome = .unsupported,
            .reason = "the engine does not expose the type of an uncaught exception",
        };
        if (std.mem.eql(u8, actual, n.type)) {
            const family = if (n.phase == .parse) absent else null;
            return if (family) |f| .{
                .outcome = .unsupported,
                .reason = try std.fmt.allocPrint(arena, "the engine rejects valid programs with {s} too", .{f.name}),
            } else .{ .outcome = .pass };
        }
    }
    return fail(arena, "expected {s} in phase {t}, got {s} in phase {t}", .{ n.type, n.phase, name, t.stage });
}

fn fail(arena: std.mem.Allocator, comptime format: []const u8, args: anytype) !Verdict {
    return .{ .outcome = .fail, .reason = try wire.clip(arena, try std.fmt.allocPrint(arena, format, args)) };
}
