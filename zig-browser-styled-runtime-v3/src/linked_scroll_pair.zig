//! Local programmatic-scroll host with exactly two held active sheet pins.
//! Intentionally keeps the authored flat-layout scope; it does not pick a
//! first-frame archive presentation profile or enable dynamic input.
const std = @import("std");
const paint = @import("painter");
const transport = @import("transport");
const origin = @import("programmatic_origin.zig");
const sheets = @import("frozen_two_sheets.zig");

const Capture = struct {
    io: std.Io,
    diagnostics: *std.Io.Writer,
    port: u16,
    document_path: []const u8,
    base: []u8,
    used: usize = 0,
    pair: sheets.FrozenPair,

    fn fromOpaque(ctx: *anyopaque) *Capture {
        return @ptrCast(@alignCast(ctx));
    }

    fn load(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const capture = fromOpaque(ctx);
        var local: [513]u8 = undefined;
        // Share the closed same-directory interpretation of the single
        // linked fixture, not the more permissive archive-origin grammar.
        const relative = if (std.mem.startsWith(u8, href, "./")) next: {
            const suffix = href[2..];
            if (suffix.len == 0 or suffix[0] == '/') return error.InvalidStylesheetReference;
            break :next suffix;
        } else href;
        const canonical = try transport.capturedStylesheetPath(capture.document_path, null, relative, &local);
        if ((try capture.pair.expect(canonical)) == null) {
            if (capture.pair.stage != .measure) return error.UnsealedStylesheet;
            const scratch = capture.base[capture.used..];
            const received = try transport.fetchStylesheetAt(capture.io, capture.port, "/", canonical, scratch[0..@min(scratch.len, remaining)]);
            try capture.pair.seal(canonical, received);
            capture.used += received.len;
        }
        return capture.pair.consume(canonical, remaining);
    }

    fn beforeRepeat(ctx: *anyopaque) anyerror!void {
        try fromOpaque(ctx).pair.beginPaint();
    }

    fn beforePublish(ctx: *anyopaque) anyerror!void {
        try fromOpaque(ctx).pair.finish();
    }

    fn onAdmissionFailure(ctx: *anyopaque, phase: paint.LinkedAdmissionPhase, err: anyerror, receipt: *const paint.Certification) void {
        const d = fromOpaque(ctx).diagnostics;
        if (receipt.blocked) |b| {
            d.print("Linked snapshot {s} refused normalized CSS rule {d} at byte {d}: {s}\n", .{
                @tagName(phase), b.rule.index, b.rule.offset, b.reason,
            }) catch {};
        } else {
            d.print("Linked snapshot {s} did not certify a frame: {s}\n", .{ @tagName(phase), @errorName(err) }) catch {};
        }
        if (receipt.rules_examined != 0) {
            d.print("Linked snapshot CSS examined {d}; admitted {d}; proved absent {d}\n", .{
                receipt.rules_examined, receipt.rules_admitted, receipt.rules_proven_absent,
            }) catch {};
        }
    }
};

fn number(comptime T: type, raw: []const u8) !T {
    if (raw.len == 0) return error.InvalidViewportArgument;
    for (raw) |d| if (!std.ascii.isDigit(d)) return error.InvalidViewportArgument;
    return std.fmt.parseInt(T, raw, 10) catch error.InvalidViewportArgument;
}

fn pin(raw: []const u8) ![32]u8 {
    var bytes: [32]u8 = undefined;
    if (raw.len != 64) return error.InvalidFrozenSheetSet;
    _ = std.fmt.hexToBytes(&bytes, raw) catch return error.InvalidFrozenSheetSet;
    return bytes;
}

fn digest(bytes: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &out, .{});
    return out;
}

// linked-scroll-pair PORT DOC DOC_SHA CSS_A SHA_A CSS_B SHA_B WIDTH HEIGHT OFFSET
pub fn run(init: std.process.Init, args: []const [:0]const u8, diagnostics: *std.Io.Writer) !void {
    if (args.len != 10) return error.InvalidViewportArgument;
    const port = try number(u16, args[0]);
    const paths = [2][]const u8{ args[3], args[5] };
    if (port == 0) return error.InvalidViewportArgument;
    for (paths) |path| {
        if (std.mem.eql(u8, args[1], path)) return error.InvalidViewportArgument;
        try transport.validateCaptureStylesheetRoute(path);
    }
    const source_pin = try pin(args[2]);
    const pair = try sheets.FrozenPair.init(.{
        .{ .path = paths[0], .sha256 = try pin(args[4]) },
        .{ .path = paths[1], .sha256 = try pin(args[6]) },
    });
    const options: @TypeOf(paint.default_options) = .{
        .width = try number(u32, args[7]),
        .height = try number(u32, args[8]),
        .scroll_y = try number(u32, args[9]),
        .outer = 0,
        .padding = 0,
        .gap = 0,
    };
    if (options.width == 0 or options.height == 0 or options.width > 2048 or options.height > 2048 or
        options.scroll_y > 16_777_216)
        return error.InvalidViewportArgument;
    const source = try init.gpa.alloc(u8, paint.document_byte_limit);
    defer init.gpa.free(source);
    const response = try transport.fetchDocumentForInitialSnapshotAt(init.io, port, args[1], source);
    if (!std.mem.eql(u8, &digest(response.body), &source_pin)) return error.FrozenDocumentIdentityMismatch;
    const quiet = try origin.proveQuietDocument(.{
        .cause = .host_instant_root_probe,
        .scripts_disabled = true,
        .fragment_present = false,
        .refresh_header_present = response.refresh_present,
        .fresh_no_focused_target = true,
        .host_pointer_outside = true,
        .dispatched_user_input = false,
        .live_or_resumable_session = false,
        // This entry point constructs a new offline candidate directly from
        // the fetched HTML. No persistent document ranges, text-control
        // ranges, restored history/find state, or input can enter it.
        .document_selection = .fresh_collapsed,
        .control_selection = .fresh_collapsed,
    }, response.body);
    // Each successful body occupies its own stable interval in one bounded
    // aggregate buffer. Prior response memory is never used as scratch.
    const css_storage = try init.gpa.alloc(u8, paint.certified_stylesheet_byte_limit);
    defer init.gpa.free(css_storage);
    var capture: Capture = .{ .io = init.io, .diagnostics = diagnostics, .port = port, .document_path = args[1], .base = css_storage, .pair = pair };
    var frame: std.Io.Writer.Allocating = .init(init.gpa);
    defer frame.deinit();
    const max_y = try paint.linkedProgrammaticObserved(init.gpa, response.body, options, .{ .ctx = &capture, .load = Capture.load }, .{
        .ctx = &capture,
        .before_repeat = Capture.beforeRepeat,
        .before_publish = Capture.beforePublish,
        .quiet_document = .{
            .source_sha256 = quiet.source_sha256,
            .pointer = .outside,
            .focus = .absent,
            .press = .absent,
            .document = .immutable,
            .timing = .instantaneous_snapshot,
            .document_ranges = switch (quiet.document_selection) {
                .unknown => .unknown,
                .fresh_collapsed => .absent_or_collapsed,
                .populated => .noncollapsed,
            },
            .control_ranges = switch (quiet.control_selection) {
                .unknown => .unknown,
                .fresh_collapsed => .absent_or_collapsed,
                .populated => .noncollapsed,
            },
        },
        .on_admission_failure = Capture.onAdmissionFailure,
    }, &frame.writer);
    var buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try stdout.interface.writeAll("{\"state\":");
    try std.json.Stringify.value(.{
        .cause = "host_instant_root_probe",
        .offset_y = options.scroll_y,
        .max_y = max_y,
        .document_sha256 = std.fmt.bytesToHex(source_pin, .lower),
        .stylesheet_sha256 = [2][64]u8{
            std.fmt.bytesToHex(pair.pins[0].sha256, .lower),
            std.fmt.bytesToHex(pair.pins[1].sha256, .lower),
        },
    }, .{}, &stdout.interface);
    try stdout.interface.writeAll(",\"frame\":");
    try stdout.interface.writeAll(frame.written());
    try stdout.interface.writeAll("}\n");
    try stdout.interface.flush();
}
