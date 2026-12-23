//! Source-pinned common initialization/observation for both pilot executables.
//! No external URLs, arbitrary selectors, source JS, or product default wiring.
const std = @import("std");
const paint = @import("painter");
const transport = @import("transport");
const layout = @import("layout");
const journey = @import("journey_http.zig");
const core = @import("owned_form_submit_session.zig");
const driver = @import("owned_form_dual_driver.zig");
const intent = @import("owned_form_host_intent.zig");

pub const Fixture = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    port: u16,
    regular: []u8,
    bold: []u8,
    fonts: paint.TrustedFonts,
    html_storage: []u8,
    html: []const u8,
    css_storage: []u8,
    css: []const u8,
    nonce: [16]u8,

    pub fn load(init: std.process.Init) !Fixture {
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        if (args.len != 4) return error.ExpectedPilotPortAndTwoPinnedFonts;
        const port = try std.fmt.parseInt(u16, args[1], 10);
        if (port == 0) return error.ExpectedPilotPortAndTwoPinnedFonts;
        const a = init.gpa;
        const regular = try std.Io.Dir.cwd().readFileAlloc(init.io, args[2], a, .limited(1024 * 1024));
        errdefer a.free(regular);
        const bold = try std.Io.Dir.cwd().readFileAlloc(init.io, args[3], a, .limited(1024 * 1024));
        errdefer a.free(bold);
        const fonts = try paint.TrustedFonts.init(regular, bold);
        const start = try journey.Path.absolute("/start");
        const html_buf = try a.alloc(u8, paint.document_byte_limit);
        errdefer a.free(html_buf);
        const response = try transport.fetchDocumentWithMetadataAt(init.io, port, start.slice(), html_buf);
        try core.validateStart(&response, try pin(start_sha, 32));
        const css_buf = try a.alloc(u8, paint.certified_stylesheet_byte_limit);
        errdefer a.free(css_buf);
        const css = try transport.fetchStylesheetAt(init.io, port, start.slice(), "/theme.css", css_buf);
        var nonce: [16]u8 = undefined;
        try init.io.randomSecure(&nonce);
        if (std.mem.allEqual(u8, &nonce, 0)) return error.InvalidOwnedFormSessionNonce;
        return .{
            .allocator = a,
            .io = init.io,
            .port = port,
            .regular = regular,
            .bold = bold,
            .fonts = fonts,
            .html_storage = html_buf,
            .html = response.body,
            .css_storage = css_buf,
            .css = css,
            .nonce = nonce,
        };
    }

    pub fn attach(self: *const Fixture) !core.Session {
        const prefs: paint.Preferences = .{
            .owned_form_value = .{ .document_sha256 = try pin(start_sha, 32), .input_id = "query", .value = "" },
            .capture_sheet_budget = true,
            .body_geometry = .standards_block_fixture,
            .fragmentless_initial_snapshot = true,
            .initial_pointer_outside = true,
            .initial_focus = .fresh_scripts_off,
            .reference_runtime = .chromium_158_linux_headless_stock,
            .scroll_behavior = .static_fixed_offset,
        };
        var options: layout.Options = paint.default_options;
        options.width = 420;
        options.height = 260;
        options.outer = 0;
        options.padding = 0;
        options.gap = 0;
        const result: core.Pin = .{
            .target = "/results?q=cafe+%26+tea%2B%3F&go=search",
            .body_sha256 = try pin(result_sha, 32),
        };
        return core.Session.initNativePilot(self.allocator, self.io, self.port, try journey.Path.absolute("/start"), self.html, "/theme.css", self.css, try pin(css_sha, 32), options, prefs, &self.fonts, result, self.nonce);
    }

    pub fn deinit(self: *Fixture) void {
        self.allocator.free(self.css_storage);
        self.allocator.free(self.html_storage);
        self.allocator.free(self.bold);
        self.allocator.free(self.regular);
        self.* = undefined;
    }
};

const start_sha = "6376b1f909c6b5d210d49f697e5092e5d87c6c2f407ec4426657ba8fb35c9a4a";
const result_sha = "c70f05e6c76e11f02b05e403e7a28015de5e8eb4dbbdd5fcbaccd75bdf4c26f9";
const css_sha = "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792";

fn pin(hex: []const u8, comptime n: usize) ![n]u8 {
    if (hex.len != n * 2) return error.InvalidOwnedFormWireDigest;
    for (hex) |c| if (!(c >= '0' and c <= '9' or c >= 'a' and c <= 'f')) return error.InvalidOwnedFormWireDigest;
    var out: [n]u8 = undefined;
    _ = try std.fmt.hexToBytes(&out, hex);
    return out;
}

pub fn write(w: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, w);
    try w.writeByte('\n');
    try w.flush();
}

pub fn record(w: *std.Io.Writer, b: *const driver.Bridge, origin: []const u8, operation: []const u8, err: ?anyerror) !void {
    const state = try b.observe();
    const painted = try b.nativeFrame();
    const f = if (state.field) |lease| std.fmt.bytesToHex(lease.stable_id, .lower) else null;
    const s = if (state.submitter) |lease| std.fmt.bytesToHex(lease.stable_id, .lower) else null;
    const n = std.fmt.bytesToHex(state.version.nonce, .lower);
    const document = std.fmt.bytesToHex(state.document_sha256, .lower);
    const frame = std.fmt.bytesToHex(state.frame_json_sha256, .lower);
    const bgra = std.fmt.bytesToHex(painted.bgra_sha256, .lower);
    const value = state.value;
    try write(w, .{
        .kind = "state",
        .operation = operation,
        .input_origin = origin,
        .revision = state.version.revision,
        .surface_nonce = n[0..],
        .path = state.document_path,
        .document_sha256 = document[0..],
        .field_stable_id = if (f) |*x| x[0..] else null,
        .submitter_stable_id = if (s) |*x| x[0..] else null,
        .value = if (value) |*v| v.slice() else null,
        .focused = state.focused,
        .value_missing = state.value_missing,
        .back = state.back,
        .forward = state.forward,
        .frame_json_sha256 = frame[0..],
        .bgra_sha256 = bgra[0..],
        .native_glyph_coverage_samples = painted.native_glyph_samples,
        .tape_instances = painted.tape_instances,
        .tape_events = painted.tape_events,
        .@"error" = if (err) |e| @errorName(e) else null,
    });
}

const ActionWire = struct {
    command: enum { current, focus, fill, submit, back, forward },
    revision: ?u64 = null,
    nonce: ?[]const u8 = null,
    stable_id: ?[]const u8 = null,
    value: ?[]const u8 = null,
};

/// No headless clicks, CSS selectors, coordinates or URL fields. Decode
/// old identifiers literally, then the same browser actor checks authority.
pub fn semanticLine(a: std.mem.Allocator, b: *driver.Bridge, line: []const u8) !void {
    if (line.len == 0 or line.len > 4096) return error.InvalidOwnedFormCommand;
    const decoded = try std.json.parseFromSlice(ActionWire, a, line, .{});
    defer decoded.deinit();
    const x = decoded.value;
    if (x.command == .current) {
        if (x.nonce != null or x.revision != null or x.stable_id != null or x.value != null) return error.InvalidOwnedFormCommand;
        return;
    }
    const version: intent.Revision = .{
        .nonce = try pin(x.nonce orelse return error.InvalidOwnedFormCommand, 16),
        .revision = x.revision orelse return error.InvalidOwnedFormCommand,
    };
    if (x.command == .back or x.command == .forward) {
        if (x.stable_id != null or x.value != null) return error.InvalidOwnedFormCommand;
        return b.agent(if (x.command == .back) .{ .back = version } else .{ .forward = version });
    }
    const ref: intent.Reference = .{
        .observed = version,
        .stable_id = try pin(x.stable_id orelse return error.InvalidOwnedFormCommand, 32),
        .role = if (x.command == .submit) .submitter else .field,
    };
    if (x.command != .fill and x.value != null) return error.InvalidOwnedFormCommand;
    try b.agent(switch (x.command) {
        .focus => .{ .focus = ref },
        .fill => .{ .replace = .{ .target = ref, .text = try intent.Text.from(x.value orelse return error.InvalidOwnedFormCommand) } },
        .submit => .{ .submit = ref },
        .current, .back, .forward => unreachable,
    });
}

pub fn recoverable(e: anyerror) bool {
    return switch (e) {
        error.StaleReference, error.StaleRevision, error.UnknownControl, error.WrongControlRole, error.InvalidOwnedFormCommand, error.InvalidOwnedFormWireDigest, error.UnknownField, error.DuplicateField, error.SyntaxError, error.UnexpectedToken, error.InvalidInput, error.UnownedWindowText, error.UnsupportedWindowText, error.UnsupportedWindowKey, error.NoOwnedFormBackEntry, error.NoOwnedFormForwardEntry => true,
        else => false,
    };
}
