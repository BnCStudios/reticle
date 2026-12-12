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

/// Standalone passive highlight witness. Deliberately does not grant the
/// other quiet CSS capabilities on the programmatic root observer.
pub const InitialSelection = struct {
    source_sha256: [32]u8,
    generation: u32,
    document_ranges: enum { unknown, absent_or_collapsed, noncollapsed },
    control_ranges: enum { unknown, absent_or_collapsed, noncollapsed },

    pub fn permits(self: InitialSelection, source: []const u8, generation: u32) bool {
        if (generation == 0 or generation != self.generation or self.document_ranges != .absent_or_collapsed or
            self.control_ranges != .absent_or_collapsed) return false;
        const observer: Proof = .{ .source_sha256 = self.source_sha256 };
        return observer.matchesSource(source);
    }
};

test "initial selection authorization binds source and generation and both independent native ranges" {
    const source = "<!doctype html><p>first";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    var observed: InitialSelection = .{
        .source_sha256 = digest,
        .generation = 9,
        .document_ranges = .absent_or_collapsed,
        .control_ranges = .absent_or_collapsed,
    };
    try std.testing.expect(observed.permits(source, 9));
    try std.testing.expect(!observed.permits(source ++ " ", 9));
    try std.testing.expect(!observed.permits(source, 8));
    try std.testing.expect(!observed.permits(source, 0));
    observed.control_ranges = .noncollapsed;
    try std.testing.expect(!observed.permits(source, 9));
    observed.control_ranges = .unknown;
    try std.testing.expect(!observed.permits(source, 9));
    observed.control_ranges = .absent_or_collapsed;
    observed.document_ranges = .noncollapsed;
    try std.testing.expect(!observed.permits(source, 9));
    observed.document_ranges = .unknown;
    try std.testing.expect(!observed.permits(source, 9));
}

/// Complete native parsed connected HTML input census for this immutable
/// document/revision. A true zero file count does not remove selectors
/// and does not grant inactive controls in any mutable/resumed session.
pub const IndependentNoFileOwner = struct {
    source_sha256: [32]u8,
    generation: u32,
    connected_html_input_count: u16,
    lifetime: enum { unknown, immutable_one_shot, mutable },

    pub fn permits(self: IndependentNoFileOwner, source: []const u8, generation: u32) bool {
        if (self.lifetime != .immutable_one_shot or generation == 0 or self.generation != generation) return false;
        const origin: Proof = .{ .source_sha256 = self.source_sha256 };
        return origin.matchesSource(source);
    }
};

test "independent no-file ownership never follows an epoch or changes to source bytes" {
    const source = "<!doctype html><input type=radio><input>";
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &h, .{});
    var measured: IndependentNoFileOwner = .{ .source_sha256 = h, .generation = 91, .connected_html_input_count = 2, .lifetime = .immutable_one_shot };
    try std.testing.expect(measured.permits(source, 91));
    try std.testing.expect(!measured.permits(source, 90));
    try std.testing.expect(!measured.permits(source, 0));
    try std.testing.expect(!measured.permits(source ++ "<input type=file>", 91));
    measured.lifetime = .mutable;
    try std.testing.expect(!measured.permits(source, 91));
    measured.lifetime = .unknown;
    try std.testing.expect(!measured.permits(source, 91));
}

/// Independent stock search-decoration membership, not generic native
/// input rights. A real search owner keeps its paint gate closed even when
/// display:none, hidden, or outside the viewport. Unproved lifetime is no proof.
pub const NativeResetCensus = struct {
    source_sha256: [32]u8,
    generation: u32,
    connected_html_input_count: u16,
    connected_search_input_count: u16,
    /// Optional because no partially observed or unknown roster is equivalent
    /// to an observed zero. Roles come from one actual complete HTML census.
    connected_native_owner_mask: ?u16 = null,
    lifetime: enum { unknown, immutable_one_shot, mutable },

    fn binds(self: NativeResetCensus, source: []const u8, generation: u32) bool {
        if (self.lifetime != .immutable_one_shot or generation == 0 or self.generation != generation or
            self.connected_search_input_count > self.connected_html_input_count) return false;
        const origin: Proof = .{ .source_sha256 = self.source_sha256 };
        return origin.matchesSource(source);
    }

    pub fn permits(self: NativeResetCensus, source: []const u8, generation: u32) bool {
        return self.connected_search_input_count == 0 and self.binds(source, generation);
    }

    pub fn permitsAbsentCohort(self: NativeResetCensus, source: []const u8, generation: u32, cohort: u16, known: u16, search: u16) bool {
        const actual = self.connected_native_owner_mask orelse return false;
        if (cohort == 0 or cohort & ~known != 0 or actual & ~known != 0 or
            actual & cohort != 0 or (actual != 0 and self.connected_html_input_count == 0) or
            ((actual & search != 0) != (self.connected_search_input_count != 0))) return false;
        return self.binds(source, generation);
    }
};

pub const InitialFileControls = struct {
    source_sha256: [32]u8,
    generation: u32,
    html_input_count: u16,
    file_input_count: u16,
    observed_native_input_owners: ?u16 = null,
    lifetime: enum { unknown, one_shot_no_mutation, mutable },

    pub fn nativeOwners(self: InitialFileControls, source: []const u8, generation: u32) ?u16 {
        if (self.lifetime != .one_shot_no_mutation or generation == 0 or generation != self.generation or
            self.file_input_count > self.html_input_count)
            return null;
        const origin: Proof = .{ .source_sha256 = self.source_sha256 };
        return if (origin.matchesSource(source)) self.observed_native_input_owners else null;
    }

    pub fn noFileOwner(self: InitialFileControls, source: []const u8, generation: u32) bool {
        if (self.lifetime != .one_shot_no_mutation or self.file_input_count != 0 or
            generation == 0 or generation != self.generation)
            return false;
        const origin: Proof = .{ .source_sha256 = self.source_sha256 };
        return origin.matchesSource(source);
    }
};

test "file-pseudo paint needs complete fresh owner authority, not input resemblance or stale counts" {
    const source = "<!doctype html><input type=radio>";
    var origin: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &origin, .{});
    var snapshot: InitialFileControls = .{
        .source_sha256 = origin,
        .generation = 7,
        .html_input_count = 1,
        .file_input_count = 0,
        .lifetime = .one_shot_no_mutation,
    };
    try std.testing.expect(snapshot.noFileOwner(source, 7));
    try std.testing.expect(!snapshot.noFileOwner(source, 6));
    try std.testing.expect(!snapshot.noFileOwner(source ++ "<input type=file>", 7));
    snapshot.file_input_count = 1;
    try std.testing.expect(!snapshot.noFileOwner(source, 7));
    snapshot.file_input_count = 0;
    snapshot.lifetime = .mutable;
    try std.testing.expect(!snapshot.noFileOwner(source, 7));
    snapshot.lifetime = .unknown;
    try std.testing.expect(!snapshot.noFileOwner(source, 7));
}

test "native input inventory cannot move across generations or mutable source authority" {
    const source = "<!doctype html><input type=search>";
    var origin: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &origin, .{});
    var proof: InitialFileControls = .{
        .source_sha256 = origin,
        .generation = 2,
        .html_input_count = 1,
        .file_input_count = 0,
        .observed_native_input_owners = 1,
        .lifetime = .one_shot_no_mutation,
    };
    try std.testing.expectEqual(@as(?u16, 1), proof.nativeOwners(source, 2));
    try std.testing.expect(proof.nativeOwners(source, 0) == null);
    try std.testing.expect(proof.nativeOwners(source, 3) == null);
    try std.testing.expect(proof.nativeOwners(source ++ " ", 2) == null);
    proof.lifetime = .mutable;
    try std.testing.expect(proof.nativeOwners(source, 2) == null);
    proof.lifetime = .unknown;
    try std.testing.expect(proof.nativeOwners(source, 2) == null);
    proof.lifetime = .one_shot_no_mutation;
    proof.observed_native_input_owners = null;
    try std.testing.expect(proof.nativeOwners(source, 2) == null);
}

test "independent search decoration census only grants the unchanged zero-search snapshot" {
    const doc = "<!doctype html><input type=file><input type=radio><input>";
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(doc, &h, .{});
    var effect: NativeResetCensus = .{
        .source_sha256 = h,
        .generation = 11,
        .connected_html_input_count = 3,
        .connected_search_input_count = 0,
        .lifetime = .immutable_one_shot,
    };
    try std.testing.expect(effect.permits(doc, 11));
    try std.testing.expect(!effect.permits(doc, 0));
    try std.testing.expect(!effect.permits(doc, 12));
    try std.testing.expect(!effect.permits(doc ++ "<input type=search>", 11));
    effect.connected_search_input_count = 1;
    try std.testing.expect(!effect.permits(doc, 11));
    effect.connected_search_input_count = 0;
    effect.lifetime = .mutable;
    try std.testing.expect(!effect.permits(doc, 11));
    effect.lifetime = .unknown;
    try std.testing.expect(!effect.permits(doc, 11));
}

test "separate temporal attached owner cohort requires a complete same-generation role roster" {
    // Numeric bits are only opaque fixture roles in this standalone leaf;
    // the actual exact census passes the shared style registry bits.
    const search: u16 = 1;
    const temporal: u16 = 0b00111110;
    const unrelated: u16 = 0b01000000;
    const known = search | temporal | unrelated;
    const doc = "<!doctype html><input type=number><input type=search>";
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(doc, &h, .{});
    var proven: NativeResetCensus = .{
        .source_sha256 = h,
        .generation = 31,
        .connected_html_input_count = 2,
        .connected_search_input_count = 1,
        .connected_native_owner_mask = unrelated | search,
        .lifetime = .immutable_one_shot,
    };
    try std.testing.expect(!proven.permits(doc, 31));
    try std.testing.expect(proven.permitsAbsentCohort(doc, 31, temporal, known, search));
    try std.testing.expect(!proven.permitsAbsentCohort(doc, 30, temporal, known, search));
    try std.testing.expect(!proven.permitsAbsentCohort(doc ++ "<input type=time>", 31, temporal, known, search));
    for (1..6) |shift| {
        proven.connected_native_owner_mask = unrelated | search | (@as(u16, 1) << @as(u4, @intCast(shift)));
        try std.testing.expect(!proven.permitsAbsentCohort(doc, 31, temporal, known, search));
    }
    proven.connected_native_owner_mask = null;
    try std.testing.expect(!proven.permitsAbsentCohort(doc, 31, temporal, known, search));
    proven.connected_native_owner_mask = 0x80 | search;
    try std.testing.expect(!proven.permitsAbsentCohort(doc, 31, temporal, known, search));
    proven.connected_native_owner_mask = unrelated;
    try std.testing.expect(!proven.permitsAbsentCohort(doc, 31, temporal, known, search));
    proven.connected_native_owner_mask = search;
    proven.lifetime = .mutable;
    try std.testing.expect(!proven.permitsAbsentCohort(doc, 31, temporal, known, search));
    proven.lifetime = .unknown;
    try std.testing.expect(!proven.permitsAbsentCohort(doc, 31, temporal, known, search));
}

test "spin proof does not borrow separate temporal absence when number is live" {
    const search: u16 = 1;
    const temporal: u16 = 0b00111110;
    const number: u16 = 0b01000000;
    const unrelated_range: u16 = 0b10000000;
    const known = search | temporal | number | unrelated_range;
    const raw = "<!doctype html><input type=number hidden><input type=range>";
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &hash, .{});
    const proof: NativeResetCensus = .{
        .source_sha256 = hash,
        .generation = 11,
        .connected_html_input_count = 2,
        .connected_search_input_count = 0,
        .connected_native_owner_mask = number | unrelated_range,
        .lifetime = .immutable_one_shot,
    };
    try std.testing.expect(proof.permits(raw, 11));
    try std.testing.expect(proof.permitsAbsentCohort(raw, 11, temporal, known, search));
    try std.testing.expect(!proof.permitsAbsentCohort(raw, 11, temporal | number, known, search));
    const quiet = "<!doctype html><input type=range>";
    var specimen = proof;
    std.crypto.hash.sha2.Sha256.hash(quiet, &specimen.source_sha256, .{});
    specimen.connected_html_input_count = 1;
    specimen.connected_native_owner_mask = unrelated_range;
    try std.testing.expect(specimen.permitsAbsentCohort(quiet, 11, temporal | number, known, search));
    try std.testing.expect(!specimen.permitsAbsentCohort(raw, 11, temporal | number, known, search));
    try std.testing.expect(!specimen.permitsAbsentCohort(quiet, 12, temporal | number, known, search));
    try std.testing.expect(!specimen.permitsAbsentCohort(quiet ++ "<input type=time>", 11, temporal | number, known, search));
    specimen.connected_native_owner_mask = null;
    try std.testing.expect(!specimen.permitsAbsentCohort(quiet, 11, temporal | number, known, search));
    specimen.connected_native_owner_mask = unrelated_range;
    specimen.lifetime = .mutable;
    try std.testing.expect(!specimen.permitsAbsentCohort(quiet, 11, temporal | number, known, search));
}
