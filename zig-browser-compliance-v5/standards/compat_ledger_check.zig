const std = @import("std");

const ledger_bytes = @embedFile("wpt_compat_ledger.json");
const census_bytes = @embedFile("visual-v34/full-suite-census.json");

const Pins = struct {
    wpt_revision: []const u8,
    wpt_manifest_sha256: []const u8,
    wpt_manifest_version: u32,
    test262_revision: []const u8,
    census_sha256: []const u8,
};

const Lane = struct {
    id: []const u8,
    evidence_class: []const u8,
    unit: []const u8,
    census_directory: ?[]const u8 = null,
    denominator: u64,
    exercised: u64,
    passed: u64,
    mismatches: u64,
    inconclusive: u64,
    unsupported: u64,
    skipped: u64,
    not_run: u64,
    allows_pooling: bool,
    fallback_to_reference_browser: bool,
};

const UnsupportedFeature = struct {
    id: []const u8,
    lane_id: []const u8,
    evidence_class: []const u8,
    status: []const u8,
    affected_count: u64,
};

const Ledger = struct {
    schema: u32,
    standards_compliance_claimed: bool,
    pins: Pins,
    lanes: []const Lane,
    unsupported_features: []const UnsupportedFeature,
};

const CensusPins = struct {
    wpt: []const u8,
    wpt_manifest_sha256: []const u8,
    wpt_manifest_version: u32,
    test262: []const u8,
};

const CensusHtmlParser = struct {
    records: u64,
};

const CensusTest262 = struct {
    standalone: u64,
};

const CensusDir = struct {
    test_variants: u64,
};

const CensusManifestDirs = struct {
    css: CensusDir,
    html: CensusDir,
    dom: CensusDir,
};

const CensusWpt = struct {
    manifest_by_directory: CensusManifestDirs,
};

const Census = struct {
    pins: CensusPins,
    html_parser: CensusHtmlParser,
    test262: CensusTest262,
    wpt: CensusWpt,
};

fn isAllowedEvidenceClass(name: []const u8) bool {
    return std.mem.eql(u8, name, "parser_subset") or
        std.mem.eql(u8, name, "offline_fixture") or
        std.mem.eql(u8, name, "real_browser_evidence") or
        std.mem.eql(u8, name, "standards_compliance");
}

fn verifyLedgerAgainstCensus(ledger: Ledger, census: Census, actual_census_hex: []const u8) !void {
    if (ledger.schema != 1) return error.UnsupportedSchema;
    if (ledger.standards_compliance_claimed) return error.InvalidComplianceClaim;
    if (!std.mem.eql(u8, ledger.pins.wpt_revision, census.pins.wpt)) return error.WptRevisionMismatch;
    if (!std.mem.eql(u8, ledger.pins.wpt_manifest_sha256, census.pins.wpt_manifest_sha256)) return error.ManifestHashMismatch;
    if (ledger.pins.wpt_manifest_version != census.pins.wpt_manifest_version) return error.ManifestVersionMismatch;
    if (!std.mem.eql(u8, ledger.pins.test262_revision, census.pins.test262)) return error.Test262RevisionMismatch;
    if (!std.mem.eql(u8, ledger.pins.census_sha256, actual_census_hex)) return error.CensusHashMismatch;

    var seen_css = false;
    var seen_html = false;
    var seen_dom = false;
    var seen_parser = false;
    var seen_test262 = false;

    for (ledger.lanes) |lane| {
        if (!isAllowedEvidenceClass(lane.evidence_class)) return error.InvalidEvidenceClass;
        if (std.mem.eql(u8, lane.evidence_class, "standards_compliance")) return error.InvalidComplianceClaim;
        if (lane.allows_pooling) return error.PoolingForbidden;
        if (lane.fallback_to_reference_browser) return error.HiddenFallbackForbidden;
        if (lane.denominator == 0) return error.ZeroDenominator;

        const sum_exercised = lane.passed + lane.mismatches + lane.inconclusive + lane.unsupported;
        if (sum_exercised != lane.exercised) return error.ExercisedMismatch;
        if (lane.exercised + lane.skipped + lane.not_run != lane.denominator) return error.DenominatorMismatch;

        if (std.mem.eql(u8, lane.id, "wpt_css_sealed_default")) {
            seen_css = true;
            if (lane.denominator != census.wpt.manifest_by_directory.css.test_variants) return error.CssDenominatorMismatch;
            if (!std.mem.eql(u8, lane.evidence_class, "real_browser_evidence")) return error.EvidenceClassMismatch;
        } else if (std.mem.eql(u8, lane.id, "wpt_html")) {
            seen_html = true;
            if (lane.denominator != census.wpt.manifest_by_directory.html.test_variants) return error.HtmlDenominatorMismatch;
            if (!std.mem.eql(u8, lane.evidence_class, "real_browser_evidence")) return error.EvidenceClassMismatch;
        } else if (std.mem.eql(u8, lane.id, "wpt_dom")) {
            seen_dom = true;
            if (lane.denominator != census.wpt.manifest_by_directory.dom.test_variants) return error.DomDenominatorMismatch;
            if (!std.mem.eql(u8, lane.evidence_class, "real_browser_evidence")) return error.EvidenceClassMismatch;
        } else if (std.mem.eql(u8, lane.id, "html_parser_dat")) {
            seen_parser = true;
            if (lane.denominator != census.html_parser.records) return error.ParserDenominatorMismatch;
            if (!std.mem.eql(u8, lane.evidence_class, "parser_subset")) return error.EvidenceClassMismatch;
        } else if (std.mem.eql(u8, lane.id, "test262_standalone")) {
            seen_test262 = true;
            if (lane.denominator != census.test262.standalone) return error.Test262DenominatorMismatch;
            if (!std.mem.eql(u8, lane.evidence_class, "real_browser_evidence")) return error.EvidenceClassMismatch;
        }

        if (lane.unsupported > 0 or lane.skipped > 0 or lane.not_run > 0) {
            var documented = false;
            for (ledger.unsupported_features) |uf| {
                if (std.mem.eql(u8, uf.lane_id, lane.id)) {
                    if (!std.mem.eql(u8, uf.evidence_class, lane.evidence_class)) return error.EvidenceClassMismatch;
                    if (uf.affected_count == 0) return error.ZeroAffectedCount;
                    documented = true;
                }
            }
            if (!documented) return error.UndocumentedGap;
        }
    }

    if (!seen_css or !seen_html or !seen_dom or !seen_parser or !seen_test262) {
        return error.MissingRequiredLane;
    }
}

test "pinned WPT compatibility ledger matches census and invariants" {
    const allocator = std.testing.allocator;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(census_bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);

    const parsed_ledger = try std.json.parseFromSlice(Ledger, allocator, ledger_bytes, .{
        .ignore_unknown_fields = true,
    });
    defer parsed_ledger.deinit();

    const parsed_census = try std.json.parseFromSlice(Census, allocator, census_bytes, .{
        .ignore_unknown_fields = true,
    });
    defer parsed_census.deinit();

    try verifyLedgerAgainstCensus(parsed_ledger.value, parsed_census.value, &hex);
}

test "ledger verifier rejects hidden fallback and denominator drift" {
    const allocator = std.testing.allocator;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(census_bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);

    const parsed_ledger = try std.json.parseFromSlice(Ledger, allocator, ledger_bytes, .{
        .ignore_unknown_fields = true,
    });
    defer parsed_ledger.deinit();

    const parsed_census = try std.json.parseFromSlice(Census, allocator, census_bytes, .{
        .ignore_unknown_fields = true,
    });
    defer parsed_census.deinit();

    const mut_lanes = try allocator.dupe(Lane, parsed_ledger.value.lanes);
    defer allocator.free(mut_lanes);

    var bad = parsed_ledger.value;
    bad.lanes = mut_lanes;

    mut_lanes[0].fallback_to_reference_browser = true;
    try std.testing.expectError(error.HiddenFallbackForbidden, verifyLedgerAgainstCensus(bad, parsed_census.value, &hex));

    mut_lanes[0].fallback_to_reference_browser = false;
    mut_lanes[0].passed += 1;
    try std.testing.expectError(error.ExercisedMismatch, verifyLedgerAgainstCensus(bad, parsed_census.value, &hex));
}
