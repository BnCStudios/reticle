//! Observation from the managed one-shot snapshot host. Style callers can
//! consume only the fact required by the projection; DOM shape is separate.
const std = @import("std");

pub const CssUse = enum { cursor_paint, terminal_hover, positive_focus, terminal_press, immutable_html, literal_inert_metadata, selection_paint_absent };

pub const Proof = struct {
    source_sha256: [32]u8,
    pointer: enum { unknown, outside } = .unknown,
    focus: enum { unknown, absent } = .unknown,
    press: enum { unknown, absent } = .unknown,
    document: enum { unknown, immutable } = .unknown,
    timing: enum { unknown, instantaneous_snapshot } = .unknown,
    document_ranges: enum { unknown, absent_or_collapsed, noncollapsed } = .unknown,
    control_ranges: enum { unknown, absent_or_collapsed, noncollapsed } = .unknown,

    pub fn matchesSource(self: Proof, source: []const u8) bool {
        var actual: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &actual, .{});
        return std.mem.eql(u8, &actual, &self.source_sha256);
    }

    pub fn permits(self: Proof, use: CssUse) bool {
        // Only a frozen document was observed. Never apply these facts to a
        // resumed session, later input event, rewrite, or other document.
        if (self.document != .immutable) return false;
        return switch (use) {
            .cursor_paint, .terminal_hover => self.pointer == .outside,
            .positive_focus => self.focus == .absent,
            .terminal_press => self.press == .absent,
            .immutable_html => true,
            .selection_paint_absent => self.document_ranges == .absent_or_collapsed and
                self.control_ranges == .absent_or_collapsed and self.timing == .instantaneous_snapshot,
            .literal_inert_metadata => self.pointer == .outside and self.focus == .absent and
                self.press == .absent and self.timing == .instantaneous_snapshot,
        };
    }
};

test "outside pointer does not prove focus, press or inert timing" {
    const source = "<!doctype html><p>authored</p>";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    var proof: Proof = .{ .source_sha256 = digest, .pointer = .outside };
    try std.testing.expect(proof.matchesSource(source));
    try std.testing.expect(!proof.matchesSource(source ++ " "));
    try std.testing.expect(!proof.permits(.cursor_paint));
    proof.document = .immutable;
    try std.testing.expect(proof.permits(.cursor_paint));
    try std.testing.expect(proof.permits(.terminal_hover));
    try std.testing.expect(proof.permits(.immutable_html));
    try std.testing.expect(!proof.permits(.positive_focus));
    try std.testing.expect(!proof.permits(.terminal_press));
    try std.testing.expect(!proof.permits(.literal_inert_metadata));
    proof.focus = .absent;
    try std.testing.expect(proof.permits(.positive_focus));
    proof.press = .absent;
    try std.testing.expect(proof.permits(.terminal_press));
    try std.testing.expect(!proof.permits(.literal_inert_metadata));
    proof.timing = .instantaneous_snapshot;
    try std.testing.expect(proof.permits(.literal_inert_metadata));
    try std.testing.expect(!proof.permits(.selection_paint_absent));
    proof.document_ranges = .absent_or_collapsed;
    try std.testing.expect(!proof.permits(.selection_paint_absent));
    proof.control_ranges = .noncollapsed;
    try std.testing.expect(!proof.permits(.selection_paint_absent));
    proof.control_ranges = .absent_or_collapsed;
    try std.testing.expect(proof.permits(.selection_paint_absent));
    proof.document_ranges = .noncollapsed;
    try std.testing.expect(!proof.permits(.selection_paint_absent));
}
