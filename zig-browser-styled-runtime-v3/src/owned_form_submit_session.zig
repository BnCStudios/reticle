//! One explicitly pinned, passive local GET form journey. The typed
//! controls come from the real frame; URLs and fields cannot be supplied
//! by NDJSON. All candidate bytes and history are staged before publication.
const std = @import("std");
const history = @import("form_submit_history.zig");
const transport = @import("transport");
const paint = @import("painter");
const layout = @import("layout");
const frame = @import("owned_frame.zig");
const journey = @import("journey_http.zig");

pub const Pin = struct {
    target: []const u8,
    body_sha256: [32]u8,
};

const Rendered = struct {
    json: []u8,
    bgra: ?paint.OwnedFormBgraEvidence,

    fn deinit(self: *Rendered, a: std.mem.Allocator) void {
        if (self.bgra) |*image| image.frame.deinit();
        a.free(self.json);
        self.* = undefined;
    }
};

const Host = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    port: u16,
    start: journey.Path,
    sheet_path: []const u8,
    sheet_sha256: [32]u8,
    options: layout.Options,
    prefs: paint.Preferences,
    fonts: *const paint.TrustedFonts,
    result: Pin,
    native_nonce: ?[16]u8,

    fn render(self: *const Host, path: journey.Path, html: []const u8, css: []const u8, value: ?[]const u8, facts: ?*paint.OwnedFormSubmitSurface, revision: u64) !Rendered {
        var prefs = self.prefs;
        var observed: ?paint.OwnedFormSubmitSurface = null;
        if (value) |held| {
            prefs.owned_form_value.?.value = held;
            if (facts == null) return error.UnsupportedOwnedFormSubmitSurface;
            prefs.owned_form_submit_surface = &observed;
        } else {
            prefs.owned_form_value = null;
            prefs.owned_form_submit_surface = null;
        }
        var sheet: frame.Sheet = .{ .document = path, .route = self.sheet_path, .bytes = css };
        var out: std.Io.Writer.Allocating = .init(self.gpa);
        defer out.deinit();
        var trace: paint.Certification = .{};
        const loader: paint.StylesheetLoader = .{ .ctx = &sheet, .load = frame.Sheet.load };
        var bgra: ?paint.OwnedFormBgraEvidence = null;
        errdefer if (bgra) |*image| image.frame.deinit();
        if (self.native_nonce) |nonce| {
            bgra = try paint.snapshotWithOwnedFormBgra(self.gpa, html, self.options, prefs, loader, &trace, self.fonts, .{
                .nonce = nonce,
                .revision = revision,
            }, &out.writer);
        } else {
            try paint.snapshotWithTrustedFonts(self.gpa, html, self.options, prefs, loader, &trace, self.fonts, &out.writer);
        }
        if (!sheet.read or out.written().len == 0 or out.written().len > journey.max_frame_bytes)
            return error.UnsupportedOwnedFormSubmitFrame;
        const Projection = struct {
            viewport: struct { width: u32, height: u32 },
            actions: []std.json.Value,
        };
        const decoded = try std.json.parseFromSlice(Projection, self.gpa, out.written(), .{ .ignore_unknown_fields = true });
        defer decoded.deinit();
        if (decoded.value.actions.len != 0 or decoded.value.viewport.width != self.options.width or
            decoded.value.viewport.height != self.options.height)
            return error.UnsupportedOwnedFormSubmitFrame;
        if (facts) |caller| caller.* = observed orelse return error.UnsupportedOwnedFormSubmitSurface;
        return .{ .json = try out.toOwnedSlice(), .bgra = bgra };
    }

    fn cssFor(self: *const Host, document_path: []const u8, storage: []u8) ![]const u8 {
        const bytes = try transport.fetchStylesheetAt(self.io, self.port, document_path, self.sheet_path, storage);
        if (!matches(bytes, self.sheet_sha256)) return error.InvalidOwnedFormStylesheetDigest;
        return bytes;
    }

    fn startFrame(self: *const Host, value: []const u8, facts: *paint.OwnedFormSubmitSurface, revision: u64) !Rendered {
        const storage = try self.gpa.alloc(u8, paint.document_byte_limit);
        defer self.gpa.free(storage);
        const response = try transport.fetchDocumentWithMetadataAt(self.io, self.port, self.start.slice(), storage);
        try validateStart(&response, self.prefs.owned_form_value.?.document_sha256);
        const css_storage = try self.gpa.alloc(u8, paint.certified_stylesheet_byte_limit);
        defer self.gpa.free(css_storage);
        const css = try self.cssFor(self.start.slice(), css_storage);
        return self.render(self.start, response.body, css, value, facts, revision);
    }

    fn resultFrame(self: *const Host, facts: *const paint.OwnedFormSubmitSurface, value: []const u8, revision: u64) !Rendered {
        const action = try journey.Path.absolute(facts.action.get());
        const storage = try self.gpa.alloc(u8, paint.document_byte_limit);
        defer self.gpa.free(storage);
        const response = try transport.fetchOwnedFormResultAt(self.io, self.port, .{
            .action_path = action.slice(),
            .field = .{ .name = facts.field_name.get(), .value = value },
            .required = facts.required,
            .submitter = if (facts.submit_name) |*name| .{ .name = name.get(), .value = facts.submit_value.get() } else null,
            .allowed_exact_target = self.result.target,
            .response_sha256 = self.result.body_sha256,
        }, storage);
        const css_storage = try self.gpa.alloc(u8, paint.certified_stylesheet_byte_limit);
        defer self.gpa.free(css_storage);
        const css = try self.cssFor(action.slice(), css_storage);
        return self.render(action, response.body, css, null, null, revision);
    }
};

const State = struct {
    revision: u64 = 1,
    steps: history.History = .{},
    frame_bytes: []u8,
    bgra: ?paint.OwnedFormBgraEvidence,
    facts: paint.OwnedFormSubmitSurface,
    input_focused: bool = false,

    fn replace(self: *State, host: *const Host, steps: history.History, staged: Rendered, revision: u64, focused: bool) void {
        if (self.bgra) |*old| old.frame.deinit();
        host.gpa.free(self.frame_bytes);
        self.frame_bytes = staged.json;
        self.bgra = staged.bgra;
        self.steps = steps;
        self.revision = revision;
        self.input_focused = focused;
    }

    fn focusWithoutRepaint(self: *State, revision: u64) void {
        // This pilot has a logical input focus observation, not a new CSS
        // focus-ring oracle. Re-lease the identical immutable pixels.
        if (self.bgra) |*kept| kept.frame.receipt.revision.revision = revision;
        self.input_focused = true;
        self.revision = revision;
    }
};

pub const Command = union(enum) {
    current,
    focus: struct { revision: u64, id: []const u8 },
    fill: struct { revision: u64, id: []const u8, value: []const u8 },
    submit: struct { revision: u64, id: []const u8 },
    back: u64,
    forward: u64,
};

fn decode(value: std.json.Value) !Command {
    const invalid = error.InvalidOwnedFormSubmitCommand;
    if (value != .object) return invalid;
    const object = value.object;
    const word = object.get("command") orelse return invalid;
    if (word != .string) return invalid;
    if (eq(word.string, "current")) {
        if (object.count() != 1) return invalid;
        return .current;
    }
    const digits = object.get("revision") orelse return invalid;
    if (digits != .number_string) return invalid;
    for (digits.number_string) |ch| if (ch < '0' or ch > '9') return invalid;
    const revision = std.fmt.parseInt(u64, digits.number_string, 10) catch return invalid;
    if (eq(word.string, "back") or eq(word.string, "forward")) {
        if (object.count() != 2) return invalid;
        return if (eq(word.string, "back")) .{ .back = revision } else .{ .forward = revision };
    }
    const id = object.get("id") orelse return invalid;
    if (id != .string) return invalid;
    if (eq(word.string, "submit") and object.count() == 3)
        return .{ .submit = .{ .revision = revision, .id = id.string } };
    const text = object.get("value") orelse return invalid;
    if (!eq(word.string, "fill") or object.count() != 4 or text != .string) return invalid;
    return .{ .fill = .{ .revision = revision, .id = id.string, .value = text.string } };
}

fn decodeLine(a: std.mem.Allocator, line: []const u8, session: *Session) !void {
    const parsed = std.json.parseFromSlice(std.json.Value, a, line, .{ .parse_numbers = false }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidOwnedFormSubmitCommand,
    };
    defer parsed.deinit();
    try session.applyCommand(try decode(parsed.value));
}

fn applyTyped(host: *const Host, state: *State, html: []const u8, css: []const u8, command: Command) !void {
    const observed = switch (command) {
        .current => return,
        .focus => |focus| focus.revision,
        .fill => |fill| fill.revision,
        .submit => |submit| submit.revision,
        .back, .forward => |revision| revision,
    };
    if (observed != state.revision) return error.StaleRevision;
    const revision = std.math.add(u64, state.revision, 1) catch return error.OwnedFormEditRevisionLimit;
    switch (command) {
        .current => unreachable,
        .focus => |focus| {
            if (state.steps.stage() != .form or !eq(focus.id, host.prefs.owned_form_value.?.input_id))
                return error.UnknownOwnedFormEditField;
            if (!state.input_focused) state.focusWithoutRepaint(revision);
        },
        .fill => |edit| {
            if (!eq(edit.id, host.prefs.owned_form_value.?.input_id)) return error.UnknownOwnedFormEditField;
            const next = try state.steps.afterFill(edit.value);
            var facts: paint.OwnedFormSubmitSurface = undefined;
            var staged = try host.render(host.start, html, css, edit.value, &facts, revision);
            errdefer staged.deinit(host.gpa);
            try requireSameFacts(&facts, &state.facts);
            state.replace(host, next, staged, revision, state.input_focused);
        },
        .submit => |click| {
            if (state.steps.stage() != .form or !eq(click.id, state.facts.submit_id.get()))
                return error.UnknownOwnedFormSubmitter;
            const value = state.steps.formValue();
            if (state.facts.required and value.slice().len == 0) {
                state.focusWithoutRepaint(revision);
                return;
            }
            const next = try state.steps.afterSubmit(value.slice());
            const staged = try host.resultFrame(&state.facts, value.slice(), revision);
            state.replace(host, next, staged, revision, false);
        },
        .back => {
            const next = try state.steps.afterBack();
            const value = next.formValue();
            var facts: paint.OwnedFormSubmitSurface = undefined;
            var staged = try host.startFrame(value.slice(), &facts, revision);
            errdefer staged.deinit(host.gpa);
            try requireSameFacts(&facts, &state.facts);
            state.replace(host, next, staged, revision, false);
        },
        .forward => {
            const next = try state.steps.afterForward();
            const frozen = next.submitted() orelse return error.NoForwardEntry;
            const staged = try host.resultFrame(&state.facts, frozen.slice(), revision);
            state.replace(host, next, staged, revision, false);
        },
    }
}

fn requireSameFacts(a: *const paint.OwnedFormSubmitSurface, b: *const paint.OwnedFormSubmitSurface) !void {
    const same_names = if (a.submit_name) |*an|
        if (b.submit_name) |*bn| eq(an.get(), bn.get()) else false
    else
        b.submit_name == null;
    if (!eq(a.action.get(), b.action.get()) or !eq(a.field_name.get(), b.field_name.get()) or
        a.required != b.required or !same_names or !eq(a.submit_value.get(), b.submit_value.get()) or
        !eq(a.submit_id.get(), b.submit_id.get()) or !std.meta.eql(a.input_box, b.input_box) or
        !std.meta.eql(a.submit_box, b.submit_box))
        return error.UnsupportedOwnedFormSubmitSurface;
}

fn write(w: *std.Io.Writer, host: *const Host, state: *const State) !void {
    const active = state.steps.stage() == .form;
    const value = state.steps.formValue();
    const field_id = host.prefs.owned_form_value.?.input_id;
    try w.writeAll("{");
    try w.print("\"revision\":{d},\"path\":", .{state.revision});
    try std.json.Stringify.value(if (active) host.start.slice() else host.result.target, .{}, w);
    try w.writeAll(",\"field_id\":");
    try std.json.Stringify.value(if (active) field_id else @as(?[]const u8, null), .{}, w);
    try w.writeAll(",\"value\":");
    try std.json.Stringify.value(if (active) value.slice() else @as(?[]const u8, null), .{}, w);
    try w.writeAll(",\"submit_id\":");
    try std.json.Stringify.value(if (active) state.facts.submit_id.get() else @as(?[]const u8, null), .{}, w);
    try w.writeAll(",\"focused\":");
    try std.json.Stringify.value(if (active and state.input_focused) field_id else @as(?[]const u8, null), .{}, w);
    try w.writeAll(",\"valueMissing\":");
    try std.json.Stringify.value(if (active) state.facts.required and value.slice().len == 0 else @as(?bool, null), .{}, w);
    try w.print(",\"back\":{s},\"forward\":{s},\"frame\":", .{
        if (state.steps.canGoBack()) "true" else "false",
        if (state.steps.canGoForward()) "true" else "false",
    });
    try w.writeAll(state.frame_bytes);
    try w.writeAll("}\n");
    try w.flush();
}

/// A single transaction owner, independent of the window and wire readers.
/// The caller keeps source, stylesheet, fonts and route pins alive until deinit.
/// Only a serialized session actor calls applyCommand; an OS callback must not.
pub const Session = struct {
    host: Host,
    state: State,
    original_html: []const u8,
    original_css: []const u8,

    pub const Observation = struct {
        revision: u64,
        form_document_sha256: [32]u8,
        document_path: []const u8,
        document_sha256: [32]u8,
        value_missing: ?bool,
        field_id: []const u8,
        surface: ?*const paint.OwnedFormSubmitSurface,
        value: ?history.OwnedValue,
        focused: bool,
        back: bool,
        forward: bool,
        viewport: struct { width: u32, height: u32 },
        frame_json: []const u8,
    };

    pub fn init(a: std.mem.Allocator, io: std.Io, port: u16, start: journey.Path, html: []const u8, sheet_path: []const u8, css: []const u8, sheet_sha256: [32]u8, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts, result: Pin) !Session {
        return initMode(a, io, port, start, html, sheet_path, css, sheet_sha256, options, prefs, fonts, result, null);
    }

    /// Caller owns one random nonzero session nonce before either driver is
    /// created. This does not fetch a new route or accept DOM/user code.
    pub fn initNativePilot(a: std.mem.Allocator, io: std.Io, port: u16, start: journey.Path, html: []const u8, sheet_path: []const u8, css: []const u8, sheet_sha256: [32]u8, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts, result: Pin, nonce: [16]u8) !Session {
        const expected_css = "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792";
        const css_hex = std.fmt.bytesToHex(sheet_sha256, .lower);
        const result_hex = std.fmt.bytesToHex(result.body_sha256, .lower);
        const expected_result = "c70f05e6c76e11f02b05e403e7a28015de5e8eb4dbbdd5fcbaccd75bdf4c26f9";
        if (!eq(&result_hex, expected_result) or !eq(start.slice(), "/start") or !eq(sheet_path, "/theme.css") or !eq(&css_hex, expected_css) or
            !eq(result.target, "/results?q=cafe+%26+tea%2B%3F&go=search") or std.mem.allEqual(u8, &nonce, 0))
            return error.UnsupportedOwnedBurinSource;
        return initMode(a, io, port, start, html, sheet_path, css, sheet_sha256, options, prefs, fonts, result, nonce);
    }

    fn initMode(a: std.mem.Allocator, io: std.Io, port: u16, start: journey.Path, html: []const u8, sheet_path: []const u8, css: []const u8, sheet_sha256: [32]u8, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts, result: Pin, native_nonce: ?[16]u8) !Session {
        const host: Host = .{ .gpa = a, .io = io, .port = port, .start = start, .sheet_path = sheet_path, .sheet_sha256 = sheet_sha256, .options = options, .prefs = prefs, .fonts = fonts, .result = result, .native_nonce = native_nonce };
        const proof = prefs.owned_form_value orelse return error.UnsupportedOwnedFormSubmitSurface;
        if (!matches(html, proof.document_sha256)) return error.InvalidOwnedFormStart;
        if (!matches(css, sheet_sha256)) return error.InvalidOwnedFormStylesheetDigest;
        if (proof.value.len != 0 or result.target.len == 0 or result.target.len > 512) return error.UnsupportedOwnedFormSubmitSurface;
        var facts: paint.OwnedFormSubmitSurface = undefined;
        var first = try host.render(start, html, css, "", &facts, 1);
        errdefer first.deinit(a);
        const action = facts.action.get();
        if (eq(action, start.slice()) or
            !std.mem.startsWith(u8, result.target, action) or result.target.len <= action.len or result.target[action.len] != '?')
            return error.UnsupportedOwnedFormSubmitTarget;
        return .{ .host = host, .state = .{ .frame_bytes = first.json, .bgra = first.bgra, .facts = facts }, .original_html = html, .original_css = css };
    }

    /// Borrowed geometry and frame are valid until the next mutation.
    /// Form history value is copied by value and cannot borrow stale content.
    pub fn observe(self: *const Session) Observation {
        const on_form = self.state.steps.stage() == .form;
        const form_value = self.state.steps.formValue();
        return .{
            .revision = self.state.revision,
            .form_document_sha256 = self.host.prefs.owned_form_value.?.document_sha256,
            .document_path = if (on_form) self.host.start.slice() else self.host.result.target,
            .document_sha256 = if (on_form) self.host.prefs.owned_form_value.?.document_sha256 else self.host.result.body_sha256,
            .value_missing = if (on_form) self.state.facts.required and form_value.slice().len == 0 else null,
            .field_id = self.host.prefs.owned_form_value.?.input_id,
            .surface = if (on_form) &self.state.facts else null,
            .value = if (on_form) form_value else null,
            .focused = on_form and self.state.input_focused,
            .back = self.state.steps.canGoBack(),
            .forward = self.state.steps.canGoForward(),
            .viewport = .{ .width = self.host.options.width, .height = self.host.options.height },
            .frame_json = self.state.frame_bytes,
        };
    }

    /// Actor-only borrowing. Copy into an immutable release-aware mailbox
    /// before sending to another thread; OS callbacks cannot borrow Session.
    pub fn nativePublication(self: *const Session) !*const paint.OwnedFormBgraEvidence {
        const bgra = if (self.state.bgra) |*held| held else return error.UnprovedOwnedBurinFrame;
        const version = bgra.frame.receipt.revision;
        const nonce = self.host.native_nonce orelse return error.UnprovedOwnedBurinFrame;
        if (version.revision != self.state.revision or !std.mem.eql(u8, &version.nonce, &nonce))
            return error.UnprovedOwnedBurinFrame;
        return bgra;
    }

    pub fn applyCommand(self: *Session, command: Command) !void {
        return applyTyped(&self.host, &self.state, self.original_html, self.original_css, command);
    }

    pub fn deinit(self: *Session) void {
        if (self.state.bgra) |*image| image.frame.deinit();
        self.host.gpa.free(self.state.frame_bytes);
        self.* = undefined;
    }
};

pub fn run(a: std.mem.Allocator, io: std.Io, port: u16, start: journey.Path, html: []const u8, sheet_path: []const u8, css: []const u8, sheet_sha256: [32]u8, options: layout.Options, prefs: paint.Preferences, fonts: *const paint.TrustedFonts, result: Pin) !void {
    var session = try Session.init(a, io, port, start, html, sheet_path, css, sheet_sha256, options, prefs, fonts, result);
    defer session.deinit();
    var out_buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buffer);
    const writer = &stdout.interface;
    try write(writer, &session.host, &session.state);
    var input_buffer: [4097]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(io, &input_buffer);
    const reader = &stdin.interface;
    while (true) {
        const line = reader.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => {
                try writeError(writer, session.state.revision, error.OwnedFormEditCommandLimit);
                _ = reader.discardDelimiterInclusive('\n') catch |discard_err| switch (discard_err) {
                    error.EndOfStream => return,
                    else => return discard_err,
                };
                continue;
            },
            else => return err,
        } orelse return;
        if (line.len > 4096) {
            try writeError(writer, session.state.revision, error.OwnedFormEditCommandLimit);
            continue;
        }
        if (decodeLine(a, line, &session)) |_| {
            try write(writer, &session.host, &session.state);
        } else |err| try writeError(writer, session.state.revision, err);
    }
}

fn writeError(w: *std.Io.Writer, revision: u64, err: anyerror) !void {
    try std.json.Stringify.value(.{ .@"error" = @errorName(err), .revision = revision }, .{}, w);
    try w.writeByte('\n');
    try w.flush();
}

/// Initial open and Back both accept the same pinned response contract.
pub fn validateStart(response: *const transport.DocumentResponse, digest: [32]u8) !void {
    if (response.refresh_present or
        (if (response.charset()) |charset| !std.ascii.eqlIgnoreCase(charset, "utf-8") else false) or
        !std.unicode.utf8ValidateSlice(response.body) or !matches(response.body, digest))
        return error.InvalidOwnedFormStart;
}

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn matches(body: []const u8, expected: [32]u8) bool {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(body, &digest, .{});
    return std.mem.eql(u8, &digest, &expected);
}
