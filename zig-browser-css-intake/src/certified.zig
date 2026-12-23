//! Opt-in static admission proof. This does not certify layout parity,
//! CSSOM, mutation or animation. Unknown potential winners fail closed.
const std = @import("std");
const cascade = @import("cascade");
const layer = @import("layer_plan.zig");
const reach = @import("selector_reach.zig");
const svg_mask_inline = @import("svg_mask_inline.zig");

pub const Index = reach.Index;
pub const Kind = reach.Kind;
pub const TypeAnchors = reach.TypeAnchors;
pub const staticHtmlMayContainAttribute = reach.staticHtmlMayContainAttribute;

pub const Receipt = struct {
    scope: []const u8 = "static-css-admission-v1",
    source_sha256: [64]u8 = @splat('0'),
    document_sha256: [64]u8 = @splat('0'),
    rules_examined: usize = 0,
    rules_discarded_invalid_selector: usize = 0,
    rules_inert_projected_declarations: usize = 0,
    rules_proven_absent: usize = 0,
    rules_requiring_type_absence: usize = 0,
    rules_requiring_datetime_host_absence: usize = 0,
    rules_requiring_inner_spin_host_absence: usize = 0,
    rules_requiring_search_type_absence: usize = 0,
    rules_requiring_file_or_color_host_absence: usize = 0,
    rules_requiring_attribute_name_absence: usize = 0,
    rules_requiring_initial_pointer_absence: usize = 0,
    selector_branches_pruned_for_initial_pointer: usize = 0,
    selector_type_branches_proven_absent: usize = 0,
    rules_requiring_initial_press_absence: usize = 0,
    selector_branches_pruned_for_initial_press: usize = 0,
    initial_pointer_outside: bool = false,
    programmatic_positive_terminal_hover_absent: bool = false,
    initial_focus_absent: bool = false,
    rules_requiring_initial_focus_absence: usize = 0,
    pinned_ahem_loaded: bool = false,
    container_frame: ?@import("container_frame_stage.zig").Receipt = null,
    rules_admitted: usize = 0,
    retained_selectors: usize = 0,
    retained_compounds: usize = 0,
    exact_archive_capacity: ?cascade.ExactArchiveCapacity = null,
    exact_compact_rules: usize = 0,
    fixed_scroll_declarations: usize = 0,
    static_cursor_declarations: usize = 0,
    stock_touch_scroll_declarations: usize = 0,
    stock_gecko_appearance_declarations: usize = 0,
    stock_gecko_selection_declarations: usize = 0,
    stock_unregistered_tab_size_declarations: usize = 0,
    initial_transition_declarations: usize = 0,
    initial_user_select_declarations: usize = 0,
    custom_declarations_examined: usize = 0,
    custom_declarations_retained: usize = 0,
    absent: [32]Trace = undefined,
    absent_count: usize = 0,
    blocked: ?Block = null,
    admitted_mask_definition: ?@import("linked_mask_definition.zig").Summary = null,
    blocked_post_definition_inline: ?struct { ordinal: usize, bytes: usize, sha: [32]u8 } = null,
    first_independent_passive_highlight: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    first_independent_inactive_file_selector: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    first_independent_dormant_search_decoration: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    first_independent_list_display: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    first_independent_scale_value: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    first_dormant_touch_value: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    first_scrollbar_none_value: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    proved_scrollbar_none: ?@import("independent_scrollbar_none.zig").Summary = null,
    /// Set only after final ordinary used owners exclude the actual computed
    /// display:none subtree; unrelated late failures cannot make this claim.
    proved_dormant_touch_subjects: ?usize = null,
    first_proved_dormant_touch: ?struct { subject: u32, suppressor: u32, subject_open: usize, suppressor_open: usize } = null,
    first_ordinary_button_type_where: ?struct { rule: Trace, source_sha256: [32]u8 } = null,
    dormant_temporal_reset_count: usize = 0,
    /// Preserve distinct identities and repeats in normalized source order.
    /// The trace prefix is bounded; no grant or rule limit uses this array.
    dormant_temporal_resets: [32]TemporalResetTrace = undefined,

    dormant_spin_reset_count: usize = 0,
    dormant_spin_resets: [16]SpinResetTrace = undefined,

    pub const TemporalResetTrace = ControlResetTrace(cascade.NativeInputParts.TemporalReset);
    pub const SpinResetTrace = ControlResetTrace(cascade.NativeInputParts.SpinReset);

    fn ControlResetTrace(comptime Target: type) type {
        return struct {
            rule: Trace,
            target: Target,
            source_sha256: [32]u8,
        };
    }

    fn recordDormant(comptime Target: type, entries: []ControlResetTrace(Target), count: *usize, target: Target, raw: []const u8, trace: Trace) void {
        if (count.* < entries.len) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
            entries[count.*] = .{ .rule = trace, .target = target, .source_sha256 = digest };
        }
        count.* += 1;
    }

    pub fn dormantSpinResetTrace(self: *const Receipt) []const SpinResetTrace {
        return self.dormant_spin_resets[0..@min(self.dormant_spin_reset_count, self.dormant_spin_resets.len)];
    }

    pub fn dormantTemporalResetTrace(self: *const Receipt) []const TemporalResetTrace {
        return self.dormant_temporal_resets[0..@min(self.dormant_temporal_reset_count, self.dormant_temporal_resets.len)];
    }

    fn recordRetained(self: *Receipt, parsed: *const cascade.Program, scope: cascade.SourceProfile, raw_rule: []const u8, source_trace: Trace, values: cascade.CaptureValueAuthority) void {
        if (values.independent_scale and parsed.has_author_scale and self.first_independent_scale_value == null) {
            var sha: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &sha, .{});
            self.first_independent_scale_value = .{ .rule = source_trace, .source_sha256 = sha };
        }
        if (values.independent_dormant_touch and parsed.has_independent_dormant_touch and self.first_dormant_touch_value == null) {
            var sha: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &sha, .{});
            self.first_dormant_touch_value = .{ .rule = source_trace, .source_sha256 = sha };
        }
        if (values.independent_scrollbar_none and parsed.has_independent_scrollbar_none and self.first_scrollbar_none_value == null) {
            var sha: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &sha, .{});
            self.first_scrollbar_none_value = .{ .rule = source_trace, .source_sha256 = sha };
        }
        std.debug.assert(parsed.count == 1);
        self.rules_admitted += 1;
        self.retained_selectors += parsed.selectors_count;
        self.retained_compounds += parsed.parts_count;
        // Do not infer a highlight from a selector substring or mark
        // a pruned/invalid rule. This independent profile was selected
        // after both exact source-bound fresh native ranges were proved.
        if (scope.independentPassiveHighlights() and parsed.has_selection and self.first_independent_passive_highlight == null) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &digest, .{});
            self.first_independent_passive_highlight = .{ .rule = source_trace, .source_sha256 = digest };
        }
        if (scope.independentNoFileOwner() and parsed.has_file_selector_button and self.first_independent_inactive_file_selector == null) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &digest, .{});
            self.first_independent_inactive_file_selector = .{ .rule = source_trace, .source_sha256 = digest };
        }
        if (parsed.has_independent_dormant_search_decoration and self.first_independent_dormant_search_decoration == null) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &digest, .{});
            self.first_independent_dormant_search_decoration = .{ .rule = source_trace, .source_sha256 = digest };
        }
        if (parsed.dormantTemporalResetTarget(0)) |target|
            recordDormant(cascade.NativeInputParts.TemporalReset, &self.dormant_temporal_resets, &self.dormant_temporal_reset_count, target, raw_rule, source_trace);
        if (parsed.dormantSpinResetTarget(0)) |target|
            recordDormant(cascade.NativeInputParts.SpinReset, &self.dormant_spin_resets, &self.dormant_spin_reset_count, target, raw_rule, source_trace);
        if (parsed.ruleRetainsOrdinaryButtonTypeWhere(0) and self.first_ordinary_button_type_where == null) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &digest, .{});
            self.first_ordinary_button_type_where = .{ .rule = source_trace, .source_sha256 = digest };
        }
        if (scope.independentListDisplay() and parsed.ruleDeclaresOrdinaryListDisplay(0) and self.first_independent_list_display == null) {
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw_rule, &digest, .{});
            self.first_independent_list_display = .{ .rule = source_trace, .source_sha256 = digest };
        }
    }

    pub fn absentTrace(self: *const Receipt) []const Trace {
        return self.absent[0..self.absent_count];
    }
};

const Trace = struct { index: usize, offset: usize };
const Block = struct { rule: Trace, reason: []const u8 };

const ProofError = error{ UncertifiedStylesheet, CertificationLimit };

// This is fuel for the sequential proof scan, not bytes or compiled rules.
// An authenticated fresh stock archive can contain many utilities that
// provably cannot match its unchanged DOM. Bound that scan independently.
const max_initial_archive_scanned_rules: usize = 8192;

fn examinedRuleLimit(css_profile: cascade.SourceProfile, selector_profile: cascade.SelectorParseProfile) usize {
    if (selector_profile != .chromium_158_linux_headless_stock) return layer.max_proof_rules;
    return switch (css_profile) {
        .archive_initial_certified_linked, .archive_initial_history_free_certified_linked => max_initial_archive_scanned_rules,
        else => layer.max_proof_rules,
    };
}

fn trim(raw: []const u8) []const u8 {
    return std.mem.trim(u8, raw, " \t\r\n\x0c");
}

/// A supported selector can prove this entire rule inert before reading
/// declaration values, but only when the scanned body is declaration-only
/// with escapes confined to already bounded strings. Do not treat nested
/// rules, at-rules, escapes in property/keyword tokens or comments as if
/// they were CSS string contents.
fn hasOnlyClosedStringEscapes(body: []const u8) bool {
    var cursor: usize = 0;
    var quote: ?u8 = null;
    var found = false;
    while (cursor < body.len) : (cursor += 1) {
        const ch = body[cursor];
        if (quote) |q| {
            if (ch == q) {
                quote = null;
                continue;
            }
            if (ch == '\\') {
                if (cursor + 1 >= body.len) return false;
                found = true;
                cursor += 1;
                if (body[cursor] == '\r' and cursor + 1 < body.len and body[cursor + 1] == '\n') cursor += 1;
            } else if (ch == '\r' or ch == '\n' or ch == '\x0c') return false;
            continue;
        }
        switch (ch) {
            '\'', '"' => quote = ch,
            '\\', '{', '}', '@' => return false,
            '/' => if (std.mem.startsWith(u8, body[cursor..], "/*")) {
                const end = std.mem.indexOfPos(u8, body, cursor + 2, "*/") orelse return false;
                cursor = end + 1;
            },
            else => {},
        }
    }
    return found and quote == null;
}

const TypePruned = struct { written: usize, pruned: usize };

fn pruneWidePlainTypes(source: []const u8, index: Index, out: []u8) ?TypePruned {
    const count = std.mem.count(u8, source, ",") + 1;
    if (count <= cascade.max_selector_list or count > 32) return null;
    var keep: usize = 0;
    var written: usize = 0;
    var types = std.mem.splitScalar(u8, source, ',');
    while (types.next()) |raw| {
        const branch = trim(raw);
        if (branch.len == 0 or !std.ascii.isAlphabetic(branch[0])) return null;
        for (branch) |c| if (!std.ascii.isAlphanumeric(c)) return null;
        if (!index.contains(index.ctx, .tag, branch)) continue;
        if (keep == cascade.max_selector_list) return null;
        if (branch.len + @as(usize, if (keep == 0) 0 else 1) > out.len - written) return null;
        if (keep != 0) {
            out[written] = ',';
            written += 1;
        }
        @memcpy(out[written..][0..branch.len], branch);
        written += branch.len;
        keep += 1;
    }
    if (keep == 0 or keep == count) return null;
    return .{ .written = written, .pruned = count - keep };
}

pub fn project(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, index: Index, receipt: *Receipt) ![]const u8 {
    return projectLayered(allocator, scratch_backing, source, style_attributes, index, receipt, null, .portable);
}

pub const Layers = struct {
    plan: *const layer.Plan,
    out: []cascade.RuleLayer,
    written: usize = 0,

    fn publish(self: *Layers, offset: usize, rank: ?u5) ProofError!void {
        if (rank) |id| {
            if (self.written == self.out.len) return error.CertificationLimit;
            self.out[self.written] = .{ .offset = offset, .rank = id };
            self.written += 1;
        }
    }
};

pub fn projectLayered(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, proof_index: Index, receipt: *Receipt, layers: ?*Layers, selector_profile: cascade.SelectorParseProfile) ![]const u8 {
    return projectLayeredWithOffsets(allocator, scratch_backing, source, style_attributes, proof_index, receipt, layers, selector_profile, null, .linked);
}

pub const RetainedOffset = struct { flat_offset: usize, compiled_offset: ?usize = null, compiled_ordinal: ?usize = null };

/// Optional source-offset reporting on the genuine proof path. Entries a
/// caller provided with an exact flat rule boundary are consumed once;
/// proved absent/invalid rules do not get compiled offsets.
pub fn projectLayeredWithOffsets(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, proof_index: Index, receipt: *Receipt, layers: ?*Layers, selector_profile: cascade.SelectorParseProfile, offsets: ?[]RetainedOffset, css_profile: cascade.SourceProfile) ![]const u8 {
    return projectLayeredWithOwnedInline(allocator, scratch_backing, source, style_attributes, proof_index, receipt, layers, selector_profile, offsets, css_profile, null);
}

pub fn projectLayeredWithOwnedInline(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, proof_index: Index, receipt: *Receipt, layers: ?*Layers, selector_profile: cascade.SelectorParseProfile, offsets: ?[]RetainedOffset, css_profile: cascade.SourceProfile, owned_mask: ?svg_mask_inline.Witness) ![]const u8 {
    return projectLayeredWithMaskOwner(allocator, scratch_backing, source, style_attributes, proof_index, receipt, layers, selector_profile, offsets, css_profile, if (owned_mask) |owner| .{ .standalone = owner } else null);
}

pub const MaskOwner = union(enum) {
    standalone: svg_mask_inline.Witness,
    linked_definition: @import("joint_linked_images.zig").GroupedDefinition,
    independent_linked_definition: @import("linked_mask_definition.zig").Definition,
};

pub fn projectLayeredWithMaskOwner(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, proof_index: Index, receipt: *Receipt, layers: ?*Layers, selector_profile: cascade.SelectorParseProfile, offsets: ?[]RetainedOffset, css_profile: cascade.SourceProfile, binding: ?MaskOwner) ![]const u8 {
    return projectLayeredWithSelectorAuthority(allocator, scratch_backing, source, style_attributes, proof_index, receipt, layers, selector_profile, offsets, css_profile, binding, .{});
}

/// The entry point passes this authority only after verifying the linked
/// document's real parsed input census and immutable generation.
pub fn projectLayeredWithSelectorAuthority(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, proof_index: Index, receipt: *Receipt, layers: ?*Layers, selector_profile: cascade.SelectorParseProfile, offsets: ?[]RetainedOffset, css_profile: cascade.SourceProfile, binding: ?MaskOwner, selector_authority: cascade.CaptureSelectorAuthority) ![]const u8 {
    return projectLayeredWithCaptureAuthorities(allocator, scratch_backing, source, style_attributes, proof_index, receipt, layers, selector_profile, offsets, css_profile, binding, selector_authority, .{});
}

pub fn projectLayeredWithCaptureAuthorities(allocator: std.mem.Allocator, scratch_backing: std.mem.Allocator, source: []const u8, style_attributes: []const []const u8, proof_index: Index, receipt: *Receipt, layers: ?*Layers, selector_profile: cascade.SelectorParseProfile, offsets: ?[]RetainedOffset, css_profile: cascade.SourceProfile, binding: ?MaskOwner, selector_authority: cascade.CaptureSelectorAuthority, value_authority: cascade.CaptureValueAuthority) ![]const u8 {
    if (value_authority.any() and (selector_profile != .chromium_158_linux_headless_stock or
        offsets == null or !value_authority.validFor(css_profile))) return error.UncertifiedStylesheet;
    if (selector_authority.any() and (selector_profile != .chromium_158_linux_headless_stock or offsets == null or
        !css_profile.linkedContainers() or css_profile.nativeInputParts())) return error.UnprovedNativeControlParts;
    const owned_mask: ?svg_mask_inline.Witness = if (binding) |w| switch (w) {
        .standalone => |owner| owner,
        .linked_definition => |definition| def: {
            if (!css_profile.linkedContainers() or offsets == null or
                definition.epoch.generation == 0 or std.mem.allEqual(u8, &definition.source_transcript, 0))
                return error.UncertifiedStylesheet;
            break :def definition.owner;
        },
        .independent_linked_definition => |definition| def: {
            if (!css_profile.linkedContainers() or offsets == null or definition.epoch.generation == 0 or
                definition.coverage.linked == 0 or definition.coverage.sheets < definition.coverage.linked or
                !std.mem.eql(u8, &definition.epoch.document_sha256, &definition.coverage.document) or
                std.mem.allEqual(u8, &definition.coverage.transcript, 0))
                return error.UncertifiedStylesheet;
            break :def definition.owner;
        },
    } else null;
    var index = proof_index;
    if (selector_profile != .chromium_158_linux_headless_stock) {
        index.stock_chromium_datetime_hosts_absent = false;
        index.stock_chromium_inner_spin_hosts_absent = false;
        index.stock_fixed_archive_spin_parts = false;
        index.stock_chromium_details_marker_hosts_absent = false;
        index.stock_html_type_search_absent = false;
        index.archive_input_hosts_absent = false;
        index.stock_fixed_capture_terminal_ua_parts = false;
        index.stock_html_type_color_absent = false;
        index.stock_html_type_file_absent = false;
        index.stock_html_type_range_absent = false;
        index.initial_press_absent = false;
    }
    if (css_profile.nativeInputParts()) {
        if (selector_profile != .chromium_158_linux_headless_stock or index.native_input_owners == null)
            return error.UnprovedNativeControlParts;
        // Real typed UA targets must survive author certification even
        // when their actual source-backed native owner is absent.
        index.archive_input_hosts_absent = false;
        index.stock_chromium_datetime_hosts_absent = false;
        index.stock_chromium_inner_spin_hosts_absent = false;
        index.stock_html_type_search_absent = false;
        index.stock_html_type_color_absent = false;
        index.stock_html_type_file_absent = false;
        index.stock_html_type_range_absent = false;
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    receipt.source_sha256 = std.fmt.bytesToHex(digest, .lower);
    receipt.initial_pointer_outside = index.initial_pointer_outside;
    receipt.programmatic_positive_terminal_hover_absent = index.programmatic_positive_terminal_hover_absent;
    receipt.initial_focus_absent = index.initial_focus_absent;

    if (binding != null and binding.? == .standalone and svg_mask_inline.stylesheetCompetitionPossible(source)) {
        receipt.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "UnprovedInlineMaskStylesheetCompetition" };
        return error.UncertifiedStylesheet;
    }

    // Include the full normalized stylesheet (all rule values, including
    // custom property references) and every inline style, not just winners.
    const refs = try allocator.alloc([]const u8, style_attributes.len + 1);
    defer allocator.free(refs);
    refs[0] = source;
    @memcpy(refs[1..], style_attributes);
    for (refs, 0..) |raw, ref_index| {
        // The existing unlayered rollback projection is not a general
        // rollback across named author layers. Reject until modeled.
        if (layers != null and std.ascii.findIgnoreCase(raw, "revert-layer") != null) {
            receipt.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "LayerRollbackUnproven" };
            return error.UncertifiedStylesheet;
        }
        if (!(ref_index == 0 and css_profile.archiveEscapes()) and std.mem.indexOfScalar(u8, raw, '\\') != null) {
            receipt.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "EscapedTokensUnproven" };
            return error.UncertifiedStylesheet;
        }
    }
    var checked_owner = false;
    for (style_attributes, 0..) |raw, inline_ordinal| {
        if (owned_mask) |owned| {
            if (owned.isExactSlice(raw)) {
                const actual_mode = svg_mask_inline.parse(raw) catch return error.UncertifiedStylesheet;
                if (actual_mode != owned.mode or checked_owner) return error.UncertifiedStylesheet;
                if (binding.? == .independent_linked_definition) {
                    // Use the actual typed CSS declaration reader too. The
                    // narrow mode contract does not set the profile for any
                    // other inline rule, or for the rest of the stylesheet.
                    try cascade.checkIntegralSvgMaskInline(raw);
                    receipt.admitted_mask_definition = binding.?.independent_linked_definition.summary();
                }
                checked_owner = true;
                continue;
            }
        }
        (if (css_profile == .integral_svg_mask)
            cascade.checkIntegralSvgMaskInline(raw)
        else if (css_profile.certifiedLinked())
            cascade.checkLinkedCaptureInlineFor(raw, css_profile)
        else if (css_profile.retainsRecoveredPassiveClip())
            cascade.checkRecoveredPassiveClipInline(raw)
        else
            cascade.checkInline(raw)) catch |err| {
            if (receipt.admitted_mask_definition != null) {
                var raw_digest: [32]u8 = undefined;
                std.crypto.hash.sha2.Sha256.hash(raw, &raw_digest, .{});
                receipt.blocked_post_definition_inline = .{ .ordinal = inline_ordinal + 1, .bytes = raw.len, .sha = raw_digest };
            }
            receipt.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = @errorName(err) };
            return error.UncertifiedStylesheet;
        };
    }
    if (owned_mask != null and !checked_owner) return error.UncertifiedStylesheet;

    const out = try allocator.alloc(u8, source.len);
    errdefer allocator.free(out);
    const parsed = try allocator.create(cascade.Program);
    defer allocator.destroy(parsed);
    var rule_scratch: ?[]u8 = null;
    defer if (rule_scratch) |owned| allocator.free(owned);
    var body_scratch: ?[]u8 = null;
    defer if (body_scratch) |owned| allocator.free(owned);
    var scratch: std.heap.ArenaAllocator = .init(scratch_backing);
    defer scratch.deinit();
    var written: usize = 0;
    var next_mark: usize = 0;
    var next_offset: usize = 0;
    const ranks = if (layers) |l| l.plan.ranks() else undefined;
    const examined_limit = examinedRuleLimit(css_profile, selector_profile);
    var rest = trim(source);
    while (rest.len != 0) {
        if (std.mem.startsWith(u8, rest, "/*")) {
            const end = std.mem.indexOf(u8, rest[2..], "*/") orelse return error.UncertifiedStylesheet;
            rest = trim(rest[end + 4 ..]);
            continue;
        }
        if (receipt.rules_examined >= examined_limit) {
            if (examined_limit != layer.max_proof_rules) receipt.blocked = .{
                .rule = .{ .index = receipt.rules_examined + 1, .offset = source.len - rest.len },
                .reason = "InitialArchiveRuleScanLimit",
            };
            return error.CertificationLimit;
        }
        receipt.rules_examined += 1;
        const trace: Trace = .{ .index = receipt.rules_examined, .offset = source.len - rest.len };
        var ordinal_mark: ?*RetainedOffset = null;
        if (offsets) |entries| if (next_offset < entries.len and entries[next_offset].flat_offset <= trace.offset) {
            if (entries[next_offset].flat_offset != trace.offset or entries[next_offset].compiled_offset != null or
                entries[next_offset].compiled_ordinal != null) return error.UncertifiedStylesheet;
            ordinal_mark = &entries[next_offset];
            next_offset += 1;
        };
        var rank: ?u5 = null;
        if (layers) |l| if (next_mark < l.plan.marked and l.plan.storage[next_mark].offset <= trace.offset) {
            const mark = l.plan.storage[next_mark];
            if (mark.offset != trace.offset) return error.UncertifiedStylesheet;
            rank = ranks[mark.id];
            next_mark += 1;
        };
        const boundary = cascade.findRule(rest) catch |err| {
            receipt.blocked = .{ .rule = trace, .reason = @errorName(err) };
            return error.UncertifiedStylesheet;
        };
        const selector = trim(rest[0..boundary.open]);
        if (index.programmatic_paint_only_empty_rules and ordinal_mark == null and rank == null and
            selector.len != 0 and selector[0] != '@' and
            reach.paintOnlyEmptyDeclarations(rest[boundary.open + 1 .. boundary.close]))
        {
            receipt.rules_inert_projected_declarations += 1;
            rest = trim(rest[boundary.close + 1 ..]);
            continue;
        }
        var pruned_absent_input = false;
        const raw_normalized = rest[0 .. boundary.close + 1];
        var rule = raw_normalized;
        var open = boundary.open;
        var close = boundary.close;
        var pointer_pruned: usize = 0;
        var press_pruned: usize = 0;
        rest = trim(rest[boundary.close + 1 ..]);
        const escaped = std.mem.indexOfScalar(u8, selector, '\\') != null;
        if (css_profile.archiveEscapes() and std.mem.indexOfScalar(u8, rule[open + 1 .. close], '\\') != null) {
            if (!escaped and hasOnlyClosedStringEscapes(rule[open + 1 .. close]) and reach.definitelyAbsent(selector, index)) {
                recordAbsent(receipt, trace, selector, index, false, false);
                continue;
            }
            receipt.blocked = .{ .rule = trace, .reason = "EscapedDeclarationTokensUnproven" };
            return error.UncertifiedStylesheet;
        }
        if (escaped and css_profile.archiveEscapes()) {
            var decoded: [cascade.max_archive_class_proof_bytes]u8 = undefined;
            if (cascade.singleArchiveEscapedClassFor(selector, &decoded, selector_profile)) |class| {
                if (!index.contains(index.ctx, .class, class)) {
                    receipt.rules_proven_absent += 1;
                    if (receipt.absent_count < receipt.absent.len) {
                        receipt.absent[receipt.absent_count] = trace;
                        receipt.absent_count += 1;
                    }
                    continue;
                }
            }
        }
        if (css_profile.archiveEscapes()) {
            var decoded: [cascade.max_archive_class_proof_bytes]u8 = undefined;
            const required = cascade.archiveRequiredSingleLogicalClass(selector, &decoded) orelse
                cascade.archiveRequiredCompoundClass(selector, &decoded);
            if (required) |class| {
                if (!index.contains(index.ctx, .class, class)) {
                    recordAbsent(receipt, trace, selector, index, false, false);
                    continue;
                }
            }
        }
        if (escaped and css_profile.archiveEscapes() and cascade.archiveAllArmsRequireRtlAttribute(selector)) {
            // A generic affine syntax parser is not proof that an escaped
            // RTL selector is covered by this exact archive profile.
            if (!index.stock_html_rtl_attr_absent) {
                receipt.blocked = .{ .rule = trace, .reason = "EscapedArchiveRtlSelectorUnproven" };
                return error.UncertifiedStylesheet;
            }
            // This certificate already binds the complete frozen HTML. No
            // event or class absence is deduced from authored direction.
            receipt.rules_proven_absent += 1;
            if (receipt.absent_count < receipt.absent.len) {
                receipt.absent[receipt.absent_count] = trace;
                receipt.absent_count += 1;
            }
            continue;
        }
        if (css_profile.archiveEscapes() and index.initial_pointer_outside and
            ((if (escaped) cascade.archiveAllArmsRequireInput(selector, .hover) else cascade.archivePositiveHoverFor(selector, false)) or
                cascade.archiveRequiredNestedHover(selector) or cascade.archiveRequiredFileButtonHostHover(selector)))
        {
            receipt.rules_proven_absent += 1;
            receipt.rules_requiring_initial_pointer_absence += 1;
            receipt.selector_branches_pruned_for_initial_pointer += 1;
            if (receipt.absent_count < receipt.absent.len) {
                receipt.absent[receipt.absent_count] = trace;
                receipt.absent_count += 1;
            }
            continue;
        }
        if (escaped and css_profile.archiveEscapes()) {
            const no_focus = index.initial_focus_absent and cascade.archiveAllArmsRequireInput(selector, .focus_visible);
            const no_activation = index.initial_press_absent and index.initial_pointer_outside and index.initial_focus_absent and
                cascade.archiveAllArmsRequireInput(selector, .active);
            if (no_focus or no_activation) {
                // Activation needs independent no-press, no-pointer-target
                // and no-focused-element observations, not a hover alias.
                receipt.rules_proven_absent += 1;
                if (receipt.absent_count < receipt.absent.len) {
                    receipt.absent[receipt.absent_count] = trace;
                    receipt.absent_count += 1;
                }
                if (no_activation) {
                    receipt.rules_requiring_initial_pointer_absence += 1;
                    receipt.rules_requiring_initial_press_absence += 1;
                }
                receipt.rules_requiring_initial_focus_absence += 1;
                continue;
            }
        }
        if (!escaped and cascade.definitelyMalformedSelectorListFor(selector, selector_profile)) {
            receipt.rules_discarded_invalid_selector += 1;
            continue;
        }
        if (!escaped and reach.quietBoundedListAbsent(selector, index)) {
            receipt.rules_proven_absent += 1;
            var without = index;
            without.programmatic_positive_terminal_hover_absent = false;
            if (!reach.quietBoundedListAbsent(selector, without)) receipt.rules_requiring_initial_pointer_absence += 1;
            without = index;
            without.programmatic_positive_press_absent = false;
            if (!reach.quietBoundedListAbsent(selector, without)) receipt.rules_requiring_initial_press_absence += 1;
            without = index;
            without.programmatic_positive_focus_absent = false;
            if (!reach.quietBoundedListAbsent(selector, without)) receipt.rules_requiring_initial_focus_absence += 1;
            if (receipt.absent_count < receipt.absent.len) {
                receipt.absent[receipt.absent_count] = trace;
                receipt.absent_count += 1;
            }
            continue;
        }
        if (!escaped and reach.quietPositiveFocusAbsent(selector, index)) {
            receipt.rules_proven_absent += 1;
            receipt.rules_requiring_initial_focus_absence += 1;
            if (receipt.absent_count < receipt.absent.len) {
                receipt.absent[receipt.absent_count] = trace;
                receipt.absent_count += 1;
            }
            continue;
        }
        if (!escaped and css_profile.archiveEscapes()) {
            if (index.descendantAncestryPossible) |possible| {
                if (cascade.archiveDescendantAncestry(selector)) |shape| {
                    if (!possible(index.ctx, shape.class, shape.intermediate, shape.subject)) {
                        recordAbsent(receipt, trace, selector, index, false, false);
                        continue;
                    }
                }
            }
            if (index.markerAncestryPossible) |possible| {
                if (cascade.archiveMarkerAncestry(selector)) |shape| {
                    if (!possible(index.ctx, shape.class, shape.list)) {
                        recordAbsent(receipt, trace, selector, index, false, false);
                        continue;
                    }
                }
            }
        }
        // Keep the source rule itself, not a raw-type/pruned branch proof.
        // This exception applies only to the same bare selector grammar
        // the destination parser accepts; every other rule keeps old admission.
        const retained_dormant_reset = selector_authority.target(cascade.GeneratedTarget, selector) != null;
        if (!escaped and !retained_dormant_reset and reach.definitelyAbsent(selector, index)) {
            recordAbsent(receipt, trace, selector, index, false, false);
            continue;
        }
        if (!escaped and css_profile.archiveEscapes() and index.archive_input_hosts_absent) {
            if (std.mem.indexOfScalar(u8, selector, ',')) |comma| {
                const retained = trim(selector[0..comma]);
                if (cascade.isSupportedElementCompoundSelector(retained) and
                    cascade.archiveAbsentTypedInputShape(selector[comma + 1 ..]))
                {
                    if (rule_scratch == null) rule_scratch = try allocator.alloc(u8, source.len);
                    const dest = rule_scratch.?;
                    @memcpy(dest[0..retained.len], retained);
                    @memcpy(dest[retained.len..][0 .. close - open + 1], rule[open .. close + 1]);
                    pruned_absent_input = true;
                    rule = dest[0 .. retained.len + close - open + 1];
                    open = retained.len;
                    close = rule.len - 1;
                    receipt.selector_type_branches_proven_absent += 1;
                }
            }
        }
        if (!escaped and !pruned_absent_input and index.prune_wide_type_lists and std.mem.count(u8, selector, ",") >= cascade.max_selector_list) {
            if (rule_scratch == null) rule_scratch = try allocator.alloc(u8, source.len);
            const scratch_rule = rule_scratch.?;
            if (pruneWidePlainTypes(selector, index, scratch_rule)) |projection| {
                const body_and_braces = rule[open .. close + 1];
                @memcpy(scratch_rule[projection.written..][0..body_and_braces.len], body_and_braces);
                open = projection.written;
                rule = scratch_rule[0 .. open + body_and_braces.len];
                close = rule.len - 1;
                receipt.selector_type_branches_proven_absent += projection.pruned;
            }
        }
        const project_hover = index.terminalHoverAbsent() and std.ascii.findIgnoreCase(selector, ":hover") != null;
        const project_press = (index.programmatic_positive_press_absent or
            (index.initial_press_absent and index.initial_pointer_outside and index.initial_focus_absent)) and
            std.ascii.findIgnoreCase(selector, ":active") != null;
        if (!escaped and !pruned_absent_input and (project_hover or project_press)) {
            if (rule_scratch == null) rule_scratch = try allocator.alloc(u8, source.len);
            const projected_rule = rule_scratch.?;
            if (reach.projectInitialInteractionListFor(selector, projected_rule, cascade.max_selector_list, cascade.isSupportedElementCompoundSelector, project_hover, project_press, index.initial_focus_absent, index.initial_pointer_outside and css_profile.certifiedLinked())) |projection| {
                // Compose independently proven state exclusions from the
                // original list. A retained focus-visible branch can still
                // be absent after a positive hover sibling was pruned.
                const remaining = projected_rule[0..projection.written];
                if (remaining.len == 0 or reach.definitelyAbsent(remaining, index)) {
                    recordAbsent(receipt, trace, remaining, index, projection.hover != 0, projection.press != 0);
                    continue;
                }
                const body_and_braces = rule[open .. close + 1];
                @memcpy(projected_rule[projection.written..][0..body_and_braces.len], body_and_braces);
                open = projection.written;
                rule = projected_rule[0 .. open + body_and_braces.len];
                close = rule.len - 1;
                pointer_pruned = projection.hover;
                press_pruned = projection.press;
            }
        }
        const checked = cascade.parseIntoWithCaptureAuthorities(rule, css_profile, parsed, selector_authority, value_authority);
        if (checked) |_| {} else |err| {
            if (css_profile.archiveEscapes() and (err == error.UnsupportedSelector or err == error.SelectorLimit) and
                allArchivePositiveArmsAbsent(selector, index))
            {
                recordAbsent(receipt, trace, selector, index, false, false);
                continue;
            }
            if (css_profile.archiveEscapes() and
                (err == error.UnsupportedValue or err == error.UnsupportedProperty or err == error.UnsupportedSelector or err == error.SelectorLimit))
            {
                var decoded: [cascade.max_archive_class_proof_bytes]u8 = undefined;
                const required = cascade.archiveRequiredPseudoHostClassFor(selector, &decoded, selector_profile) orelse
                    cascade.archiveRequiredFilteredHostClass(selector, &decoded) orelse
                    cascade.archiveRequiredDoubleDescendantClass(selector, &decoded) orelse
                    cascade.archiveRequiredFilteredAttributeAncestorClass(selector, &decoded) orelse if (err == error.SelectorLimit)
                    cascade.archiveRequiredDeepPositiveClass(selector, &decoded)
                else
                    cascade.archiveRequiredFailedCompoundClass(selector, &decoded);
                if (required) |class| {
                    if (!index.contains(index.ctx, .class, class)) {
                        recordAbsent(receipt, trace, selector, index, false, false);
                        continue;
                    }
                }
            }
        }
        if (layers) |l| try l.publish(written, rank);
        if (ordinal_mark) |mark| {
            mark.compiled_offset = written;
            mark.compiled_ordinal = receipt.rules_admitted;
        }
        if (checked) |_| {
            try proveNativeControlParts(parsed, index, css_profile, receipt, trace);
            if (rule.len > out.len - written) return error.CertificationLimit;
            @memcpy(out[written..][0..rule.len], rule);
            written += rule.len;
        } else |err| {
            if (err != error.DeclarationLimit) {
                receipt.blocked = .{ .rule = trace, .reason = @errorName(err) };
                return error.UncertifiedStylesheet;
            }
            const body = rule[open + 1 .. close];
            if (body_scratch == null) body_scratch = try allocator.alloc(u8, source.len);
            const projected = cascade.projectCustom(body, refs, body_scratch.?) catch |project_error| {
                // Only the byte-exact rule, in the same source position, can
                // use the exact compact path. Never project mixed declarations.
                if (project_error == error.UnsupportedCustomProjection) {
                    try validateCompact(scratch.allocator(), rule, parsed, trace, receipt, css_profile, selector_authority, value_authority);
                    try proveNativeControlParts(parsed, index, css_profile, receipt, trace);
                    if (rule.len > out.len - written) return error.CertificationLimit;
                    @memcpy(out[written..][0..rule.len], rule);
                    written += rule.len;
                    receipt.recordRetained(parsed, css_profile, raw_normalized, trace, value_authority);
                    receipt.selector_branches_pruned_for_initial_pointer += pointer_pruned;
                    receipt.selector_branches_pruned_for_initial_press += press_pruned;
                    receipt.exact_compact_rules += 1;
                    _ = scratch.reset(.free_all);
                    continue;
                }
                receipt.blocked = .{ .rule = trace, .reason = @errorName(project_error) };
                return error.UncertifiedStylesheet;
            };
            receipt.custom_declarations_examined += projected.original;
            receipt.custom_declarations_retained += projected.retained;
            const header = rule[0 .. open + 1];
            // The projector canonicalizes declaration separators. The final
            // separator is optional and could add a byte to an exact-fit rule.
            const unstripped = body_scratch.?[0..projected.written];
            const emitted = if (std.mem.endsWith(u8, unstripped, ";")) unstripped[0 .. unstripped.len - 1] else unstripped;
            if (header.len + emitted.len + 1 > out.len - written) return error.CertificationLimit;
            const start = written;
            @memcpy(out[written..][0..header.len], header);
            written += header.len;
            @memcpy(out[written..][0..emitted.len], emitted);
            written += emitted.len;
            out[written] = '}';
            written += 1;
            try validateCompact(scratch.allocator(), out[start..written], parsed, trace, receipt, css_profile, selector_authority, value_authority);
            try proveNativeControlParts(parsed, index, css_profile, receipt, trace);
            _ = scratch.reset(.free_all);
        }
        receipt.recordRetained(parsed, css_profile, raw_normalized, trace, value_authority);
        receipt.selector_branches_pruned_for_initial_pointer += pointer_pruned;
        receipt.selector_branches_pruned_for_initial_press += press_pruned;
    }
    if (layers) |l| if (next_mark != l.plan.marked) return error.UncertifiedStylesheet;
    if (offsets) |entries| if (next_offset != entries.len) return error.UncertifiedStylesheet;
    // Caller uses the navigation arena for this returned slice.
    return out[0..written];
}

fn proveNativeControlParts(parsed: *const cascade.Program, index: reach.Index, profile: cascade.SourceProfile, receipt: *Receipt, trace: Trace) !void {
    if (!profile.nativeInputParts() or parsed.native_input_required == 0) return;
    const actual = index.native_input_owners orelse return error.UnprovedNativeControlParts;
    if (actual & parsed.native_input_required == 0) return;
    receipt.blocked = .{ .rule = trace, .reason = "UnprovedActiveNativeControlPart" };
    return error.UncertifiedStylesheet;
}

fn recordAbsent(receipt: *Receipt, trace: Trace, selector: []const u8, index: reach.Index, pointer_pruned: bool, press_pruned: bool) void {
    receipt.rules_proven_absent += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutType(selector, index)) receipt.rules_requiring_type_absence += 1;
    if (pointer_pruned or (selector.len != 0 and !reach.definitelyAbsentWithoutPointer(selector, index))) receipt.rules_requiring_initial_pointer_absence += 1;
    if (press_pruned or (selector.len != 0 and !reach.definitelyAbsentWithoutPress(selector, index))) receipt.rules_requiring_initial_press_absence += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutFocus(selector, index)) receipt.rules_requiring_initial_focus_absence += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutAttributeName(selector, index)) receipt.rules_requiring_attribute_name_absence += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutDatetimeHosts(selector, index)) receipt.rules_requiring_datetime_host_absence += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutInnerSpinHosts(selector, index)) receipt.rules_requiring_inner_spin_host_absence += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutHtmlTypeSearch(selector, index)) receipt.rules_requiring_search_type_absence += 1;
    if (selector.len != 0 and !reach.definitelyAbsentWithoutFileOrColorHosts(selector, index)) receipt.rules_requiring_file_or_color_host_absence += 1;
    if (receipt.absent_count < receipt.absent.len) {
        receipt.absent[receipt.absent_count] = trace;
        receipt.absent_count += 1;
    }
}

/// Unlike pruning a false arm, every arm must establish an independently
/// absent required class. Any unknown or live class keeps the rule intact.
fn allArchivePositiveArmsAbsent(selector: []const u8, index: Index) bool {
    var at: usize = 0;
    var count: usize = 0;
    var decoded: [cascade.max_archive_class_proof_bytes]u8 = undefined;
    while (at < selector.len) {
        if (count == cascade.max_archive_positive_class_arms) return false;
        const arm = cascade.nextArchivePositiveClassArm(selector, &at) orelse return false;
        const class = cascade.archiveRequiredDeepPositiveClass(arm, &decoded) orelse
            cascade.archiveRequiredPseudoHostClass(arm, &decoded) orelse
            cascade.archiveRequiredFormStateClass(arm, &decoded) orelse
            cascade.archiveRequiredFocusVisibleDescendantClass(arm, &decoded) orelse
            cascade.archiveRequiredTwoClassState(arm, &decoded) orelse return false;
        if (index.contains(index.ctx, .class, class)) return false;
        count += 1;
    }
    return count != 0;
}

fn validateCompact(scratch: std.mem.Allocator, rule: []const u8, parsed: *cascade.Program, trace: Trace, receipt: *Receipt, css_profile: cascade.SourceProfile, selector_authority: cascade.CaptureSelectorAuthority, value_authority: cascade.CaptureValueAuthority) !void {
    cascade.parseCompactIntoWithCaptureAuthorities(rule, css_profile, parsed, scratch, selector_authority, value_authority) catch |err| {
        if (err == error.OutOfMemory) return err;
        receipt.blocked = .{ .rule = trace, .reason = @errorName(err) };
        return error.UncertifiedStylesheet;
    };
}

test "composed selector dependencies account for every necessary state proof" {
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: u8 = 0;
    const index: Index = .{ .ctx = &ctx, .contains = Oracle.present, .initial_focus_absent = true, .initial_pointer_outside = true, .initial_press_absent = true };
    var trace: Receipt = .{};
    const marker: Trace = .{ .index = 0, .offset = 0 };
    recordAbsent(&trace, marker, ".outer .group button:focus-visible", index, true, false);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_requiring_initial_pointer_absence);
    try std.testing.expectEqual(@as(usize, 1), trace.rules_requiring_initial_focus_absence);
    try std.testing.expectEqual(@as(usize, 0), trace.rules_requiring_initial_press_absence);
}

test "long escaped single-class proof omits only certified absent selectors" {
    const repeated: [912]u8 = @splat('x');
    const prefix = "utility-" ++ repeated;
    const long_class = prefix ++ "[b,c]";
    const selector = "." ++ prefix ++ "\\[b\\,c\\]";
    const Rules = struct {
        var present: bool = true;
        fn contains(_: *const anyopaque, kind: Kind, name: []const u8) bool {
            return kind != .class or (present and std.mem.eql(u8, name, long_class));
        }
    };
    var hint: u8 = 0;
    const index: Index = .{ .ctx = &hint, .contains = Rules.contains };
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const authored = selector ++ "{unknown-proof-field:red}";
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        allocator,
        allocator,
        authored,
        &.{},
        index,
        &receipt,
        null,
        .portable,
        null,
        .archive_certified_linked,
    ));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    Rules.present = false;
    defer Rules.present = true;
    receipt = .{};
    const projected = try projectLayeredWithOffsets(
        allocator,
        allocator,
        authored ++ "p{color:red}",
        &.{},
        index,
        &receipt,
        null,
        .portable,
        null,
        .archive_certified_linked,
    );
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        allocator,
        allocator,
        selector ++ ",p{unknown-proof-field:red}",
        &.{},
        index,
        &receipt,
        null,
        .portable,
        null,
        .archive_certified_linked,
    ));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "archive single positive is-branch must prove absence and cannot drop a live or alternative class" {
    const raw = ":is(.p\\.a>*){margin-bottom:5cqw}";
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "p.a"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const projected = try projectLayeredWithOffsets(a, a, raw ++ "p{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, raw, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    present = false;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        a,
        a,
        ":is(.p\\.a>*,p){margin-bottom:5cqw}",
        &.{},
        index,
        &receipt,
        null,
        .portable,
        null,
        .archive_certified_linked,
    ));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "negated hover rule refuses if the positive escaped subject is live" {
    const raw = ".not-hover\\:opacity-75:not(:hover){opacity:.75}";
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "not-hover:opacity-75"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const projected = try projectLayeredWithOffsets(a, a, raw ++ "p{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, raw, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "failed compound proof never drops a compiled rule or a live animation selector" {
    const compound = ".not-in-data-dragging\\:animate-ping:not(:where([data-dragging]) *)";
    const unknown = compound ++ "{animation:var(--animate-ping)}";
    const known = compound ++ "{opacity:.75}";
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "not-in-data-dragging:animate-ping"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const projected = try projectLayeredWithOffsets(a, a, unknown ++ known, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings(known, projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_admitted);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, unknown, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    present = false;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, compound ++ ",p{animation:var(--animate-ping)}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "deep mandatory class proof does not raise the live matcher limit" {
    const deep = ".group-not-has-peer-not-data-active\\:underline:is(:where(.group):not(:has(:is(:where(.peer):not([data-active])~*))) *)";
    const raw = deep ++ "{text-decoration-line:underline}";
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "group-not-has-peer-not-data-active:underline"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const projected = try projectLayeredWithOffsets(a, a, raw ++ "p{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, raw, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqualStrings("SelectorLimit", receipt.blocked.?.reason);
    present = false;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, deep ++ ",p{text-decoration-line:underline}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "initial pointer proof can prune live positive group hover only in an authenticated fresh capture" {
    const hover = ".group-hover\\:bg-sky-400\\/15:is(:where(.group):hover *){background-color:#00bcfe26}";
    const Seen = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var hint: u8 = 0;
    var index: Index = .{ .ctx = &hint, .contains = Seen.contains, .initial_pointer_outside = true };
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const projected = try projectLayeredWithOffsets(a, a, hover ++ "p{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_initial_pointer_absence);
    index.initial_pointer_outside = false;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, hover, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_requiring_initial_pointer_absence);
    index.initial_pointer_outside = true;
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, hover, &.{}, index, &receipt, null, .portable, null, .certified_linked));
}

test "complete failed selector group requires each positive class absent" {
    const group = ".test\\,checked:is(:where(.group):has(:checked) *),.test\\,indeterminate:is(:where(.group):has(:indeterminate) *):is(:where(.group):not(:has(:is([data-hover],[data-focus]))) *)";
    const raw = group ++ "{opacity:1}";
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "test,indeterminate"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    try std.testing.expect(allArchivePositiveArmsAbsent(group, index));
    const common = ".other:is(:where(.group):has(.dynamic) *):is(:where(.group):not(:has(:is([data-hover],[data-focus]))) *)";
    try std.testing.expect(group.len + common.len + 1 > cascade.max_selector_bytes);
    try std.testing.expect(allArchivePositiveArmsAbsent(group ++ "," ++ common, index));
    for ([_][]const u8{ group ++ ",", group ++ ",p", group ++ ",.other:not(:hover)", group ++ ",,.x:is(.body *)" }) |uncertain|
        try std.testing.expect(!allArchivePositiveArmsAbsent(uncertain, index));
    var receipt: Receipt = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const projected = try projectLayeredWithOffsets(a, a, raw ++ "p{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expect(!allArchivePositiveArmsAbsent(group, index));
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, raw, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "missing positive subject can disprove a single unsupported logical selector" {
    const a = std.testing.allocator;
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const subject: *const []const u8 = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or std.mem.eql(u8, name, subject.*);
        }
    };
    const raw = ".peer-invalid\\:visible:is(:where(.peer):invalid~*)";
    var live: []const u8 = "other";
    const index: Index = .{ .ctx = @ptrCast(&live), .contains = Seen.contains };
    try std.testing.expect(allArchivePositiveArmsAbsent(raw, index));
    try std.testing.expect(!allArchivePositiveArmsAbsent(raw ++ " .other", index));
    try std.testing.expect(!allArchivePositiveArmsAbsent(raw ++ "+.other", index));
    try std.testing.expect(!allArchivePositiveArmsAbsent(raw ++ "::before", index));
    try std.testing.expect(!allArchivePositiveArmsAbsent(raw ++ ",.other:is(:invalid)", index));
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const scratch = arena.allocator();
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(scratch, scratch, raw ++ "{visibility:visible}p{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    receipt = .{};
    live = "peer-invalid:visible";
    try std.testing.expect(!allArchivePositiveArmsAbsent(raw, index));
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(scratch, scratch, raw ++ "{visibility:visible}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "missing generated pseudo host never bypasses live first-line or marker selectors" {
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "must:exist"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ ".must\\:exist:first-line", ".must\\:exist::marker", ".must\\:exist ::marker", ".must\\:exist ::-webkit-details-marker" }) |selector| {
        const css = try std.fmt.allocPrint(a, "{s}{{color:red}}p{{color:blue}}", .{selector});
        var receipt: Receipt = .{};
        present = false;
        const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
        try std.testing.expectEqualStrings("p{color:blue}", projected);
        try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
        present = true;
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    }
}

test "all generated selector list arms must be independently absent" {
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "live:here"));
        }
    };
    const raw = ".dead\\:here ::selection,.live\\:here::selection";
    var live = false;
    const index: Index = .{ .ctx = &live, .contains = Seen.contains };
    try std.testing.expect(allArchivePositiveArmsAbsent(raw, index));
    try std.testing.expect(allArchivePositiveArmsAbsent(raw ++ ",.extra::file-selector-button,.extra::backdrop,.extra::details-content", index));
    for ([_][]const u8{
        raw ++ ",.extra ::file-selector-button", raw ++ ",.extra::unsupported-pseudo",
        raw ++ ",.extra::selection p",           raw ++ ",.extra::selection:active",
        raw ++ ",.extra:is(::selection)",        raw ++ ",",
    }) |uncertain| try std.testing.expect(!allArchivePositiveArmsAbsent(uncertain, index));
    live = true;
    try std.testing.expect(!allArchivePositiveArmsAbsent(raw, index));
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var receipt: Receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, raw ++ "{color:red}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    live = false;
    receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, raw ++ "{color:red}p{color:blue}", &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:blue}", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
}

test "absent classic generated hosts can avoid property refusal but live hosts still need proof" {
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "on:host"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{
        ".on\\:host::placeholder{font-style:italic}",
        ".on\\:host:before{font-style:italic}",
        ".on\\:host::after{font-style:italic}",
    }) |css| {
        var receipt: Receipt = .{};
        present = false;
        const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked);
        try std.testing.expectEqualStrings("", projected);
        try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
        present = true;
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    }
}

test "Chromium legacy Unicode host proof cannot hide a live unsupported generated selector" {
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "after:content-['_↗']"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".after\\:content-\\[\\'_↗\\'\\]:after{--tw-content:\" ↗\";content:var(--tw-content)}";
    var receipt: Receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .portable, null, .archive_certified_linked));
    receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "inner alternatives do not prove absence for a live outer class" {
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "open:border-black/10"));
        }
    };
    var live = false;
    const index: Index = .{ .ctx = &live, .contains = Seen.contains };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".open\\:border-black\\/10:is([open],:popover-open,:open){border-color:#0000001a}";
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    live = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "archive form state fallback only projects a wholly absent form selector list" {
    const Seen = struct {
        fn contains(raw_ctx: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw_ctx));
            return kind != .class or (present.* and std.mem.eql(u8, name, "default:outline-2"));
        }
    };
    var live = false;
    const index: Index = .{ .ctx = &live, .contains = Seen.contains };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".default\\:outline-2:default,.checked\\:appearance-auto:checked{outline-width:2px}";
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    live = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "escaped positive hover is projected only when the host attests an outside pointer" {
    const Seen = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var active: bool = false;
    var index: Index = .{ .ctx = &active, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".hover\\:border-gray-950\\/25:hover{border-color:#03071240}";
    var receipt: Receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    index.initial_pointer_outside = true;
    receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_initial_pointer_absence);
    try std.testing.expectEqual(@as(usize, 1), receipt.selector_branches_pruned_for_initial_pointer);
    for ([_][]const u8{ ".a\\:hover{color:red}", ".a\\:hover:hover,.live{color:red}" }) |held| {
        receipt = .{};
        _ = projectLayeredWithOffsets(a, a, held, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked) catch {};
        try std.testing.expectEqual(@as(usize, 0), receipt.selector_branches_pruned_for_initial_pointer);
    }
}

test "standalone positive ancestor hover uses the same pointer certificate" {
    const Seen = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var active: bool = false;
    var index: Index = .{ .ctx = &active, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ":is(.hover\\:\\*\\:text-white\\/85:hover>*){color:#ffffffd9}";
    var receipt: Receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    index.initial_pointer_outside = true;
    receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_initial_pointer_absence);
}

test "file button host hover remains guarded by the initial pointer certificate" {
    const Seen = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    var active: bool = false;
    var index: Index = .{ .ctx = &active, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".hover\\:file\\:bg-violet-100:hover::file-selector-button{background-color:var(--color-violet-100)}";
    var receipt: Receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    index.initial_pointer_outside = true;
    receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_requiring_initial_pointer_absence);
}

test "archived focus validity chain holds an unknown live subject" {
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, token: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or (present.* and std.mem.eql(u8, token, "focus:invalid:border-pink-500"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".focus\\:invalid\\:border-pink-500:focus:invalid{border-color:var(--color-pink-500)}";
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "archive active background needs a real absent class, not an uneventful press guess" {
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, token: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or (present.* and std.mem.eql(u8, token, "active:bg-blue-600"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".active\\:bg-blue-600:active{background-color:var(--color-blue-600)}";
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "archive focus descendant class must actually be absent to avoid live has matching" {
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, token: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or (present.* and std.mem.eql(u8, token, "has-focus-visible:outline-2"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".has-focus-visible\\:outline-2:has(:focus-visible){outline-style:var(--tw-outline-style);outline-width:2px}";
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "only a stock initial archive gets bounded extra rule-scan fuel" {
    const IndexHarness = struct {
        fn contains(_: *const anyopaque, kind: Kind, _: []const u8) bool {
            return kind != .class;
        }
    };
    var marker: u8 = 0;
    const index: Index = .{ .ctx = &marker, .contains = IndexHarness.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dead = ".utility\\:never{color:red}";
    const surviving = "p{color:green}";
    const css = try a.alloc(u8, max_initial_archive_scanned_rules * dead.len + surviving.len);
    for (0..max_initial_archive_scanned_rules) |i| @memcpy(css[i * dead.len ..][0..dead.len], dead);
    @memcpy(css[css.len - surviving.len ..], surviving);
    var receipt: Receipt = .{};
    try std.testing.expectError(error.CertificationLimit, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(layer.max_proof_rules, receipt.rules_examined);
    receipt = .{};
    try std.testing.expectError(error.CertificationLimit, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .portable, null, .archive_initial_certified_linked));
    try std.testing.expectEqual(layer.max_proof_rules, receipt.rules_examined);
    receipt = .{};
    try std.testing.expectError(error.CertificationLimit, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_initial_certified_linked));
    try std.testing.expectEqual(max_initial_archive_scanned_rules, receipt.rules_examined);
    try std.testing.expectEqual(max_initial_archive_scanned_rules + 1, receipt.blocked.?.rule.index);
    try std.testing.expectEqual(css.len - surviving.len, receipt.blocked.?.rule.offset);
    try std.testing.expectEqualStrings("InitialArchiveRuleScanLimit", receipt.blocked.?.reason);

    // Removing one inert rule leaves exactly 8,192, including a genuine
    // terminal declaration. It must retain that declaration verbatim.
    receipt = .{};
    const kept = try projectLayeredWithOffsets(a, a, css[dead.len..], &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_initial_history_free_certified_linked);
    try std.testing.expectEqualStrings(surviving, kept);
    try std.testing.expectEqual(max_initial_archive_scanned_rules - 1, receipt.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_admitted);
}

test "hover active disabled compound with a live class cannot use class absence" {
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, token: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or (present.* and std.mem.eql(u8, token, "sm:hover:active:disabled:opacity-75"));
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".sm\\:hover\\:active\\:disabled\\:opacity-75:hover:active:disabled{opacity:.75}";
    var receipt: Receipt = .{};
    const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("", projected);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
    present = true;
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "filtered pseudo host proof can only remove a whole unreachable archive rule" {
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, _: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or present.*;
        }
    };
    var present = false;
    const index: Index = .{ .ctx = &present, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rules = [_][]const u8{
        ".xl\\:nth-\\[4n\\+1\\]\\:line-y:nth-child(4n+1):before{content:var(--tw-content);width:200vw}",
        ".dark\\:file\\:bg-violet-600:where(.dark,.dark *)::file-selector-button{background-color:var(--color-violet-600)}",
        ".dark\\:open\\:bg-gray-950\\/50:where(.dark,.dark *):is([open],:popover-open,:open){background-color:#03071280}",
    };
    for (rules) |css| {
        present = false;
        var receipt: Receipt = .{};
        const projected = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
        try std.testing.expectEqualStrings("", projected);
        try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
        present = true;
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    }
}

test "late archive witnesses refuse to omit a live sibling or descendant selector" {
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, token: []const u8) bool {
            const selected: *const ?[]const u8 = @ptrCast(@alignCast(raw));
            return kind != .class or if (selected.*) |value| std.mem.eql(u8, value, token) else false;
        }
    };
    var selected: ?[]const u8 = null;
    const index: Index = .{ .ctx = &selected, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const controls = [_]struct { css: []const u8, live: []const u8 }{
        .{ .css = ".\\[\\&\\.is-dragging\\]\\:cursor-grabbing.is-dragging,.\\[\\&\\.is-dragging\\]\\:active\\:cursor-grabbing.is-dragging:active{cursor:grabbing}", .live = "[&.is-dragging]:active:cursor-grabbing" },
        .{ .css = ":is(:is(.\\*\\*\\:\\[\\.line\\]\\:\\*\\*\\:not-data-indent\\:animate-flash-code *).line *):not([data-indent]){animation:var(--animate-flash-code)}", .live = "**:[.line]:**:not-data-indent:animate-flash-code" },
        .{ .css = ".DocSearch-Hit[aria-selected=true] [title=\"Remove this search from favorites\"]:before:where(){background-color:#36415366}", .live = "DocSearch-Hit" },
    };
    for (controls) |control| {
        var receipt: Receipt = .{};
        selected = null;
        const projected = try projectLayeredWithOffsets(a, a, control.css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked);
        try std.testing.expectEqualStrings("", projected);
        try std.testing.expectEqual(@as(usize, 1), receipt.rules_proven_absent);
        selected = control.live;
        receipt = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, control.css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_certified_linked));
        try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    }
}

test "certificate counts only retained selector grammar and verifies compiler dimensions" {
    const Seen = struct {
        fn contains(_: *const anyopaque, kind: Kind, _: []const u8) bool {
            return kind != .class;
        }
    };
    var token: u8 = 0;
    const index: Index = .{ .ctx = &token, .contains = Seen.contains };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const css = ".gone\\:only{color:blue}p>i,a{color:red}div p{color:black}";
    var receipt: Receipt = .{};
    const retained = try projectLayeredWithOffsets(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, null, .archive_initial_certified_linked);
    try std.testing.expectEqualStrings("p>i,a{color:red}div p{color:black}", retained);
    try std.testing.expectEqual(@as(usize, 2), receipt.rules_admitted);
    try std.testing.expectEqual(@as(usize, 3), receipt.retained_selectors);
    try std.testing.expectEqual(@as(usize, 5), receipt.retained_compounds);
    const program = try a.create(cascade.Program);
    try cascade.parseExactInitialArchiveCapture(retained, program, a, null, .archive_initial_certified_linked, .{
        .rules = receipt.rules_admitted,
        .selectors = receipt.retained_selectors,
        .compounds = receipt.retained_compounds,
    });
}

test "typed escaped hover lists require positive input in every arm" {
    const Present = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = Present.contains, .initial_pointer_outside = true };
    const pair = ".group:hover .group-hover\\:rotate-1,.group:hover .group-hover\\:translate-x-\\[8px\\]{transform:rotate(1deg)}";
    const retained = "p{color:blue}";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r: Receipt = .{};
    try std.testing.expectEqualStrings(retained, try projectLayeredWithOffsets(
        a,
        a,
        pair ++ retained,
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_certified_linked,
    ));
    try std.testing.expectEqual(@as(usize, 1), r.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 1), r.rules_requiring_initial_pointer_absence);
    try std.testing.expectEqual(@as(usize, 0), r.rules_requiring_initial_press_absence);
    try std.testing.expectEqual(@as(usize, 0), r.rules_requiring_initial_focus_absence);
    r = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        a,
        a,
        ".group:hover .group-hover\\:rotate-1,p{transform:rotate(1deg)}",
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_certified_linked,
    ));
    idx.initial_pointer_outside = false;
    r = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        a,
        a,
        pair,
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_certified_linked,
    ));
}

test "archive RTL certificate requires exact frozen source evidence for escaped selectors" {
    const Present = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    var idx: Index = .{ .ctx = &token, .contains = Present.contains, .stock_html_rtl_attr_absent = true };
    const rule = ".rtl\\:-rotate-90:where([dir=rtl],[dir=rtl] *){transform:rotate(-90deg)}";
    const retained = "p{color:blue}";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r: Receipt = .{};
    try std.testing.expectEqualStrings(retained, try projectLayeredWithOffsets(
        a,
        a,
        rule ++ retained,
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_certified_linked,
    ));
    try std.testing.expectEqual(@as(usize, 1), r.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 0), r.rules_requiring_initial_pointer_absence);
    idx.stock_html_rtl_attr_absent = false;
    r = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        a,
        a,
        rule ++ retained,
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_certified_linked,
    ));
}

test "a closed quoted escape remains held unless the complete declaration-only rule is absent" {
    const Present = struct {
        fn contains(raw: *const anyopaque, kind: Kind, token: []const u8) bool {
            const live: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or !std.ascii.eqlIgnoreCase(token, "cm-errorLine") or live.*;
        }
    };
    var live = false;
    const idx: Index = .{ .ctx = &live, .contains = Present.contains };
    const css = ".sp-code-editor .cm-errorLine:after{content:\"\\26A0\";color:red}";
    const normal = "p{color:blue}";
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r: Receipt = .{};
    try std.testing.expectEqualStrings(normal, try projectLayeredWithOffsets(
        a,
        a,
        css ++ normal,
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_initial_certified_linked,
    ));
    try std.testing.expectEqual(@as(usize, 1), r.rules_proven_absent);
    live = true;
    r = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
        a,
        a,
        css ++ normal,
        &.{},
        idx,
        &r,
        null,
        .chromium_158_linux_headless_stock,
        null,
        .archive_initial_certified_linked,
    ));
    try std.testing.expectEqualStrings("EscapedDeclarationTokensUnproven", r.blocked.?.reason);
    for ([_][]const u8{
        "p,.cm-errorLine{content:\"\\26A0\"}",
        ".cm-errorLine{content:\"\\26A0\";c\\6flor:red}",
        ".cm-errorLine{content:\"\\26A0\";:not(&){color:red}}",
        ".cm-errorLine{content:\"\\26A0\";@unknown f}",
        ".cm-errorLine{content:\"\\26A0}",
    }) |bad| {
        live = false;
        r = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(
            a,
            a,
            bad,
            &.{},
            idx,
            &r,
            null,
            .chromium_158_linux_headless_stock,
            null,
            .archive_initial_certified_linked,
        ));
    }
}

test "owned SVG inline mask authenticates its unique slice and holds competing rules" {
    const Always = struct {
        fn contains(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const token: u8 = 0;
    const index: Index = .{ .ctx = &token, .contains = Always.contains };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var actual: [15]u8 = "mask-type:alpha".*;
    var copy = actual;
    const witness: svg_mask_inline.Witness = .{ .node = 5, .raw = &actual, .mode = .alpha };
    const css = "svg{width:24px}";
    var receipt: Receipt = .{};
    try std.testing.expectEqualStrings(css, try projectLayeredWithOwnedInline(allocator, allocator, css, &.{&actual}, index, &receipt, null, .portable, null, .linked, witness));
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(allocator, allocator, css, &.{&actual}, index, &receipt, null, .portable, null, .linked));
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOwnedInline(allocator, allocator, css, &.{&copy}, index, &receipt, null, .portable, null, .linked, witness));
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOwnedInline(allocator, allocator, css, &.{ &actual, &actual }, index, &receipt, null, .portable, null, .linked, witness));
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOwnedInline(allocator, allocator, "mask{all:inherit!important}", &.{&actual}, index, &receipt, null, .portable, null, .linked, witness));
}

test "pinned Unicode class absence never discards an active string marker or alternate selector" {
    const literal = ".list-\\[\\'▲\\'\\]";
    const spelling = ".list-\\[\\'\\25b2 \\'\\]";
    const style = "{list-style-type:\"▲\"}";
    const Seen = struct {
        fn contains(raw: *const anyopaque, kind: Kind, name: []const u8) bool {
            const present: *const bool = @ptrCast(@alignCast(raw));
            return kind != .class or (present.* and std.mem.eql(u8, name, "list-['▲']"));
        }
    };
    var live = false;
    const proof: Index = .{ .ctx = &live, .contains = Seen.contains };
    var certificate: Receipt = .{};
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var decoded: [128]u8 = undefined;
    try std.testing.expect(cascade.singleArchiveEscapedClassFor(literal, &decoded, .portable) == null);
    try std.testing.expectEqualStrings("list-['▲']", cascade.singleArchiveEscapedClassFor(literal, &decoded, .chromium_158_linux_headless_stock).?);
    try std.testing.expectEqualStrings("list-['▲']", cascade.singleArchiveEscapedClassFor(spelling, &decoded, .chromium_158_linux_headless_stock).?);
    try std.testing.expect(cascade.singleArchiveEscapedClassFor(literal ++ ",p", &decoded, .chromium_158_linux_headless_stock) == null);
    try std.testing.expect(cascade.singleArchiveEscapedClassFor(literal ++ " p", &decoded, .chromium_158_linux_headless_stock) == null);
    try std.testing.expect(cascade.singleArchiveEscapedClassFor(literal ++ "[", &decoded, .chromium_158_linux_headless_stock) == null);
    const profile = .chromium_158_linux_headless_stock;
    const projected = try projectLayeredWithOffsets(a, a, literal ++ style ++ "p{color:red}", &.{}, proof, &certificate, null, profile, null, .archive_certified_linked);
    try std.testing.expectEqualStrings("p{color:red}", projected);
    try std.testing.expectEqual(@as(usize, 1), certificate.rules_proven_absent);
    certificate = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, literal ++ style, &.{}, proof, &certificate, null, .portable, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), certificate.rules_proven_absent);
    certificate = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, literal ++ ",p" ++ style, &.{}, proof, &certificate, null, profile, null, .archive_certified_linked));
    try std.testing.expectEqual(@as(usize, 0), certificate.rules_proven_absent);
    live = true;
    for ([_][]const u8{ literal ++ style, spelling ++ style }) |css| {
        certificate = .{};
        try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithOffsets(a, a, css, &.{}, proof, &certificate, null, profile, null, .archive_certified_linked));
        try std.testing.expectEqual(@as(usize, 0), certificate.rules_proven_absent);
    }
}

test "search-decoration authority keeps precise authored selector through normal projection" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: u8 = 0;
    const index: Index = .{ .ctx = &ctx, .contains = Oracle.present };
    const css = "::-webkit-search-decoration{-webkit-appearance:none}";
    const profile = cascade.SourceProfile.container_certified_linked_shape_file_list_display;
    var receipt: Receipt = .{};
    var offsets = [_]RetainedOffset{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithMaskOwner(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null));
    try std.testing.expect(receipt.first_independent_dormant_search_decoration == null);
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UnprovedNativeControlParts, projectLayeredWithSelectorAuthority(a, a, css, &.{}, index, &receipt, null, .portable, &offsets, profile, null, .{ .search_decoration = true }));
    var pruning_index = index;
    pruning_index.stock_html_type_search_absent = true;
    const retained = try projectLayeredWithSelectorAuthority(a, a, css, &.{}, pruning_index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{ .search_decoration = true });
    defer a.free(retained);
    const proof = receipt.first_independent_dormant_search_decoration.?;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(css, &digest, .{});
    try std.testing.expectEqualStrings(css, retained);
    try std.testing.expectEqual(digest, proof.source_sha256);
    try std.testing.expectEqual(@as(usize, 1), proof.rule.index);
    try std.testing.expectEqual(@as(usize, 0), proof.rule.offset);
    try std.testing.expectEqual(@as(?usize, 0), offsets[0].compiled_ordinal);
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
}

test "temporal reset projection retains exact duplicate and winning ordinary rule order" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: u8 = 0;
    const index: Index = .{ .ctx = &ctx, .contains = Oracle.present, .stock_chromium_datetime_hosts_absent = true };
    const one = "::-webkit-datetime-edit{display:inline-flex}";
    const normal = "div{color:#008000}";
    const two = "::-webkit-datetime-edit{padding-block:0}";
    const src = one ++ normal ++ two;
    var offsets = [_]RetainedOffset{ .{ .flat_offset = 0 }, .{ .flat_offset = one.len }, .{ .flat_offset = one.len + normal.len } };
    var receipt: Receipt = .{};
    const profile = cascade.SourceProfile.container_certified_linked_shape_file_list_display;
    const retained = try projectLayeredWithSelectorAuthority(a, a, src, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{ .temporal_reset = true });
    defer a.free(retained);
    try std.testing.expectEqualStrings(src, retained);
    try std.testing.expectEqual(@as(usize, 2), receipt.dormant_temporal_reset_count);
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    try std.testing.expect(receipt.first_independent_dormant_search_decoration == null);
    for (receipt.dormantTemporalResetTrace(), [_][]const u8{ one, two }, [_]usize{ 1, 3 }) |trace, raw, ordinal| {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
        try std.testing.expectEqual(digest, trace.source_sha256);
        try std.testing.expectEqual(ordinal, trace.rule.index);
        try std.testing.expectEqual(cascade.NativeInputParts.TemporalReset.ua_datetime_edit, trace.target);
        try std.testing.expectEqual(@as(?usize, ordinal - 1), offsets[ordinal - 1].compiled_ordinal);
    }
}

test "ordinary button type where retains the mixed authored selector and declaration bytes" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: u8 = 0;
    const index: Index = .{ .ctx = &ctx, .contains = Oracle.present };
    const css = "button,input:where([type=button],[type=reset],[type=submit]){appearance:button}";
    var offsets = [_]RetainedOffset{.{ .flat_offset = 0 }};
    var receipt: Receipt = .{};
    const profile = cascade.SourceProfile.container_certified_linked_shape_file_list_display;
    const kept = try projectLayeredWithSelectorAuthority(a, a, css, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{ .ordinary_button_type_where = true });
    defer a.free(kept);
    try std.testing.expectEqualStrings(css, kept);
    try std.testing.expectEqual(@as(usize, 2), receipt.retained_selectors);
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(css, &h, .{});
    const proof = receipt.first_ordinary_button_type_where.?;
    try std.testing.expectEqual(h, proof.source_sha256);
    try std.testing.expectEqual(@as(usize, 1), proof.rule.index);
    try std.testing.expectEqual(@as(?usize, 0), offsets[0].compiled_ordinal);
}

test "dormant spin reset preserves duplicate author order importance and ordinary rule" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const ctx: u8 = 0;
    const index: Index = .{ .ctx = &ctx, .contains = Oracle.present, .stock_chromium_inner_spin_hosts_absent = true, .stock_fixed_archive_spin_parts = true };
    const inner = "::-webkit-inner-spin-button{height:auto!important}";
    const normal = "div{color:#008000}";
    const outer = "::-webkit-outer-spin-button{height:auto}";
    const inner_later = "::-webkit-inner-spin-button{height:12px}";
    const src = inner ++ normal ++ outer ++ inner_later;
    var offsets = [_]RetainedOffset{ .{ .flat_offset = 0 }, .{ .flat_offset = inner.len }, .{ .flat_offset = inner.len + normal.len }, .{ .flat_offset = inner.len + normal.len + outer.len } };
    var receipt: Receipt = .{};
    const profile = cascade.SourceProfile.container_certified_linked_shape_file_list_display;
    const retained = try projectLayeredWithSelectorAuthority(a, a, src, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{ .spin_reset = true });
    defer a.free(retained);
    try std.testing.expectEqualStrings(src, retained);
    try std.testing.expectEqual(@as(usize, 3), receipt.dormant_spin_reset_count);
    try std.testing.expectEqual(@as(usize, 0), receipt.rules_proven_absent);
    try std.testing.expectEqual(@as(usize, 0), receipt.dormant_temporal_reset_count);
    const wanted = [_]cascade.NativeInputParts.SpinReset{ .ua_inner_spin, .ua_outer_spin, .ua_inner_spin };
    for (receipt.dormantSpinResetTrace(), [_][]const u8{ inner, outer, inner_later }, [_]usize{ 1, 3, 4 }, wanted) |trace, raw, ordinal, target| {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
        try std.testing.expectEqual(digest, trace.source_sha256);
        try std.testing.expectEqual(ordinal, trace.rule.index);
        try std.testing.expectEqual(target, trace.target);
        try std.testing.expectEqual(@as(?usize, ordinal - 1), offsets[ordinal - 1].compiled_ordinal);
    }
}

test "linked scale admission binds the original rule bytes and does not certify paint or inline effects" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const context: u8 = 0;
    const index: Index = .{ .ctx = &context, .contains = Oracle.present };
    const source = ".paired{--x:50%;--y:125%;scale:var(--x) var(--y)}";
    const profile: cascade.SourceProfile = .container_certified_linked_shape_file_list_display_fit;
    var receipt: Receipt = .{};
    var offsets = [_]RetainedOffset{.{ .flat_offset = 0 }};
    const values: cascade.CaptureValueAuthority = .{ .independent_scale = true };
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithSelectorAuthority(a, a, source, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}));
    try std.testing.expect(receipt.first_independent_scale_value == null);
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithCaptureAuthorities(a, a, source, &.{}, index, &receipt, null, .portable, &offsets, profile, null, .{}, values));
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    const kept = try projectLayeredWithCaptureAuthorities(a, a, source, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}, values);
    defer a.free(kept);
    try std.testing.expectEqualStrings(source, kept);
    try std.testing.expectEqual(@as(?usize, 0), offsets[0].compiled_offset);
    try std.testing.expectEqual(@as(usize, 1), receipt.rules_admitted);
    const observed = receipt.first_independent_scale_value orelse return error.TestExpectedEqual;
    try std.testing.expectEqualDeep(Trace{ .index = 1, .offset = 0 }, observed.rule);
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &sha, .{});
    try std.testing.expectEqual(sha, observed.source_sha256);
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithCaptureAuthorities(a, a, source, &.{"scale:50%"}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}, values));
    try std.testing.expect(receipt.first_independent_scale_value == null);
}

test "dormant touch linked certification binds retained bytes but cannot certify an owner" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const context: u8 = 0;
    const index: Index = .{ .ctx = &context, .contains = Oracle.present };
    const source = ".target{touch-action:manipulation}";
    const profile: cascade.SourceProfile = .container_certified_linked_shape_file_list_display_fit;
    var receipt: Receipt = .{};
    var offsets = [_]RetainedOffset{.{ .flat_offset = 0 }};
    const values: cascade.CaptureValueAuthority = .{ .independent_dormant_touch = true };
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithCaptureAuthorities(a, a, source, &.{}, index, &receipt, null, .portable, &offsets, profile, null, .{}, values));
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithCaptureAuthorities(a, a, source, &.{"touch-action:manipulation"}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}, values));
    try std.testing.expect(receipt.first_dormant_touch_value == null);
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    const kept = try projectLayeredWithCaptureAuthorities(a, a, source, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}, values);
    defer a.free(kept);
    try std.testing.expectEqualStrings(source, kept);
    try std.testing.expectEqual(@as(?usize, 0), offsets[0].compiled_offset);
    const observed = receipt.first_dormant_touch_value orelse return error.TestExpectedEqual;
    try std.testing.expectEqualDeep(Trace{ .index = 1, .offset = 0 }, observed.rule);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    try std.testing.expectEqual(digest, observed.source_sha256);
    try std.testing.expect(receipt.first_proved_dormant_touch == null and receipt.proved_dormant_touch_subjects == null);
}

test "scrollbar-width:none retains exact source with independent linked rather than legacy scrollbar policy" {
    const a = std.testing.allocator;
    const Oracle = struct {
        fn present(_: *const anyopaque, _: Kind, _: []const u8) bool {
            return true;
        }
    };
    const context: u8 = 0;
    const index: Index = .{ .ctx = &context, .contains = Oracle.present };
    const source = ".target{scrollbar-width:none}";
    const profile: cascade.SourceProfile = .container_certified_linked_shape_file_list_display_fit;
    const values: cascade.CaptureValueAuthority = .{ .independent_scrollbar_none = true };
    var receipt: Receipt = .{};
    var offsets = [_]RetainedOffset{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithCaptureAuthorities(a, a, source, &.{}, index, &receipt, null, .portable, &offsets, profile, null, .{}, values));
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    try std.testing.expectError(error.UncertifiedStylesheet, projectLayeredWithCaptureAuthorities(a, a, source, &.{"scrollbar-width:none"}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}, values));
    try std.testing.expect(receipt.first_scrollbar_none_value == null);
    receipt = .{};
    offsets = .{.{ .flat_offset = 0 }};
    const kept = try projectLayeredWithCaptureAuthorities(a, a, source, &.{}, index, &receipt, null, .chromium_158_linux_headless_stock, &offsets, profile, null, .{}, values);
    defer a.free(kept);
    try std.testing.expectEqualStrings(source, kept);
    try std.testing.expectEqual(@as(?usize, 0), offsets[0].compiled_offset);
    const observed = receipt.first_scrollbar_none_value orelse return error.TestExpectedEqual;
    try std.testing.expectEqualDeep(Trace{ .index = 1, .offset = 0 }, observed.rule);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    try std.testing.expectEqual(digest, observed.source_sha256);
    try std.testing.expect(receipt.proved_scrollbar_none == null);
}
