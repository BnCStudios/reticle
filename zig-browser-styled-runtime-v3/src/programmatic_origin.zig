//! Separate host cause for an instantaneous, pointer-outside snapshot.
//! The transport passes *observations*: no caller flag or page markup can
//! substitute for the navigation and input facts checked here.
const std = @import("std");

pub const SelectionObservation = enum { unknown, fresh_collapsed, populated };

pub const Observation = struct {
    cause: enum { host_instant_root_probe, wheel, navigation_restore, document_script },
    scripts_disabled: bool,
    fragment_present: bool,
    refresh_header_present: bool,
    fresh_no_focused_target: bool,
    host_pointer_outside: bool,
    dispatched_user_input: bool,
    live_or_resumable_session: bool,
    document_selection: SelectionObservation = .unknown,
    control_selection: SelectionObservation = .unknown,
};

/// This witness grants no declaration absence and does not authorize
/// loading, media change, selector pruning, layout or paint on its own.
pub fn verify(observed: Observation, source: []const u8) !void {
    if (observed.cause != .host_instant_root_probe or !observed.scripts_disabled or
        observed.fragment_present or observed.refresh_header_present or !observed.fresh_no_focused_target or
        !observed.host_pointer_outside or observed.dispatched_user_input or observed.live_or_resumable_session)
        return error.UnsupportedProgrammaticRootOrigin;

    // Match the conservative raw-source scan used by initialFocusAbsent.
    // HTML doesn't decode entities/escapes in attribute names. Values and
    // comments containing these strings may cause safe refusal.
    for ([_][]const u8{ "autofocus", "http-equiv", "<iframe", "<frame", "<fencedframe", "<portal", "<object", "<embed" }) |needle|
        if (std.ascii.findIgnoreCase(source, needle) != null) return error.UnsupportedProgrammaticRootOrigin;
}

/// Source-bound receipt produced by the same one-shot managed host that
/// observed real response metadata. CSS consumes separate source-bound facts
/// for this immutable no-input operation. No fact transfers to a later frame.
pub const QuietDocument = struct {
    source_sha256: [32]u8,
    document_selection: SelectionObservation,
    control_selection: SelectionObservation,

    pub fn binds(self: QuietDocument, source: []const u8) bool {
        return std.mem.eql(u8, &self.source_sha256, &sourceDigest(source));
    }
};

fn sourceDigest(source: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    return digest;
}

pub fn proveQuietDocument(observed: Observation, source: []const u8) !QuietDocument {
    try verify(observed, source);
    return .{
        .source_sha256 = sourceDigest(source),
        .document_selection = observed.document_selection,
        .control_selection = observed.control_selection,
    };
}

const fresh: Observation = .{
    .cause = .host_instant_root_probe,
    .scripts_disabled = true,
    .fragment_present = false,
    .refresh_header_present = false,
    .fresh_no_focused_target = true,
    .host_pointer_outside = true,
    .dispatched_user_input = false,
    .live_or_resumable_session = false,
};
const fixture = "<!doctype html><title>Probe</title><p>content";

test "positive focus-free no-pointer host event does not equate to wheel or restore" {
    try verify(fresh, fixture);
    for ([_]@FieldType(Observation, "cause"){ .wheel, .navigation_restore, .document_script }) |cause| {
        var bad = fresh;
        bad.cause = cause;
        try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, verify(bad, fixture));
    }
}

test "every independent unsafe input or navigation fact invalidates proof" {
    inline for ([_][]const u8{ "scripts_disabled", "fragment_present", "refresh_header_present", "fresh_no_focused_target", "host_pointer_outside", "dispatched_user_input", "live_or_resumable_session" }) |flag| {
        var bad = fresh;
        @field(bad, flag) = !@field(bad, flag);
        try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, verify(bad, fixture));
    }
}

test "authored focus, nested navigation, and mixed case Refresh refuse" {
    for ([_][]const u8{
        "<button AuToFoCuS>focus</button>",
        "<META HtTp-EqUiV=refresh content='0;url=/next'>",
        "<IFRAME srcdoc='&lt;p&gt;nested'>",
    }) |source| try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, verify(fresh, source));
}


test "only a proved quiet receipt for the exact document bytes can be reused" {
    const quiet = try proveQuietDocument(fresh, fixture);
    try std.testing.expect(quiet.binds(fixture));
    try std.testing.expect(!quiet.binds(fixture ++ " "));
    var inside = fresh;
    inside.host_pointer_outside = false;
    try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, proveQuietDocument(inside, fixture));
    var refresh = fresh;
    refresh.refresh_header_present = true;
    try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, proveQuietDocument(refresh, fixture));
}

test "quiet navigation receipt does not invent fresh document or control selection" {
    const unobserved = try proveQuietDocument(fresh, fixture);
    try std.testing.expectEqual(SelectionObservation.unknown, unobserved.document_selection);
    try std.testing.expectEqual(SelectionObservation.unknown, unobserved.control_selection);
    var observed = fresh;
    observed.document_selection = .fresh_collapsed;
    observed.control_selection = .populated;
    const quiet = try proveQuietDocument(observed, fixture);
    try std.testing.expectEqual(SelectionObservation.fresh_collapsed, quiet.document_selection);
    try std.testing.expectEqual(SelectionObservation.populated, quiet.control_selection);
    observed.cause = .navigation_restore;
    try std.testing.expectError(error.UnsupportedProgrammaticRootOrigin, proveQuietDocument(observed, fixture));
}
