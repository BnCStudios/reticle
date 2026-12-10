//! Separate host cause for an instantaneous, pointer-outside snapshot.
//! The transport passes *observations*: no caller flag or page markup can
//! substitute for the navigation and input facts checked here.
const std = @import("std");

pub const Observation = struct {
    cause: enum { host_instant_root_probe, wheel, navigation_restore, document_script },
    scripts_disabled: bool,
    fragment_present: bool,
    refresh_header_present: bool,
    fresh_no_focused_target: bool,
    host_pointer_outside: bool,
    dispatched_user_input: bool,
    live_or_resumable_session: bool,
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
