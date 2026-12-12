//! Source acquisition for already-authorized sheets. Owns response limits,
//! integrity and encoding checks, and depth-first import admission. The DOM
//! walk, tag policy and capture evidence remain the responsibility of intake.
const std = @import("std");
const cascade = @import("cascade");
const viewport_media = @import("media.zig");
const integrity = @import("integrity.zig");
const declaration_support = @import("declaration_support.zig");

/// The non-certified path cannot reduce raw source through a certificate.
pub const stylesheet_byte_limit = cascade.max_linked_source;
/// Raw and normalization scratch for an opt-in linked-document certificate.
/// This is per document, not per response. The projection's rule and compiled
/// cascade budgets are independent and intentionally not raised.
pub const certified_stylesheet_byte_limit = 1024 * 1024;
// Explicit static replay only. Individual responses keep the existing cap.
pub const expanded_capture_css_byte_limit = 1280 * 1024;
pub const max_linked_stylesheets = 4;
pub const max_captured_linked_stylesheets = 8;
/// Explicit wider replay still counts every active authored occurrence.
/// Keep this independent from the per-response and aggregate byte limits.
pub const max_expanded_captured_linked_stylesheets = 32;

/// An explicit host capability for linked CSS. The view is valid until the
/// next callback, and is consumed before then. Pure callers need not supply it.
pub const ImportSheet = struct { path: []const u8, body: []const u8 };
pub const StylesheetResponse = struct {
    body: []const u8,
    explicit_utf8: bool = false,
};

pub const StylesheetLoader = struct {
    ctx: *anyopaque,
    load: *const fn (*anyopaque, []const u8, usize) anyerror![]const u8,
    /// Optional byte-aware same-origin CSS transport. This is not a new
    /// resource grant; the raw body still uses the ordinary callback budget.
    load_with_encoding: ?*const fn (*anyopaque, []const u8, usize) anyerror!StylesheetResponse = null,
    /// Optional exact-capture anonymous stylesheet authority. Must perform
    /// public response policy, MIME and body identity checks before return.
    load_anonymous_capture: ?*const fn (*anyopaque, []const u8, usize) anyerror![]const u8 = null,
    /// Same-origin authored import graph. The path must be one of the host's
    /// stable allowlist entries; response bytes may refer to reusable scratch.
    load_recovered_import: ?*const fn (*anyopaque, ?[]const u8, []const u8, usize) anyerror!ImportSheet = null,
};

const encoding = @import("stylesheet_encoding.zig");
pub const ByteInput = encoding.ByteInput;
pub const linkedCssPreamble = encoding.preamble;

const css_imports = @import("css_imports.zig");

pub const Conditions = struct {
    width: u32,
    height: u32,
    motion: viewport_media.MotionPreference,
    color: viewport_media.ColorPreference,
    reference_runtime: viewport_media.ReferenceRuntime,
    linked_css_byte_input: ByteInput,
};

pub const Linked = struct { body: []const u8, identity: ?[]const u8, explicit_utf8: bool };

/// One ledger spans inline, pinned, linked and imported source. The caller
/// discards the ledger and scratch arena on error; no partial result is valid.
pub const Budget = struct {
    remaining: usize,
    occurrences_left: usize,

    pub fn charge(self: *Budget, bytes: usize) !void {
        if (bytes > self.remaining) return error.SourceLimit;
        self.remaining -= bytes;
    }

    fn responseLimit(self: Budget) !usize {
        if (self.occurrences_left == 0) return error.StylesheetLimit;
        if (self.remaining == 0) return error.SourceLimit;
        return @min(self.remaining, certified_stylesheet_byte_limit);
    }

    /// Check integrity over the entire response including its preamble.
    /// Copy before the next callback can reuse the host response buffer.
    fn copyResponse(self: *Budget, scratch: std.mem.Allocator, remote: []const u8, ceiling: usize, metadata: ?integrity.Metadata) ![]const u8 {
        if (remote.len > ceiling) return error.StylesheetLimit;
        if (metadata) |expected| {
            if (!expected.matches(remote)) return error.StylesheetIntegrityMismatch;
        }
        if (!std.unicode.utf8ValidateSlice(remote) or std.mem.indexOfScalar(u8, remote, 0) != null)
            return error.InvalidStylesheetEncoding;
        const owned = try scratch.dupe(u8, remote);
        self.occurrences_left -= 1;
        try self.charge(owned.len);
        return owned;
    }

    pub fn loadLinked(self: *Budget, scratch: std.mem.Allocator, loader: StylesheetLoader, anonymous_capture: bool, raw_href: ?[]const u8, declared: ?[]const u8) !Linked {
        const metadata = if (declared) |value| try integrity.Metadata.parse(value) else null;
        const href = std.mem.trim(u8, raw_href orelse return error.InvalidStylesheetReference, @import("intake_tokens.zig").spaces);
        if (href.len == 0) return error.InvalidStylesheetReference;
        const ceiling = try self.responseLimit();
        var identity: ?[]const u8 = null;
        const remote: StylesheetResponse = if (loader.load_recovered_import) |capture| response: {
            const linked = try capture(loader.ctx, null, href, ceiling);
            identity = linked.path;
            break :response .{ .body = linked.body };
        } else if (anonymous_capture) response: {
            const load = loader.load_anonymous_capture orelse return error.UnsupportedStylesheetPolicy;
            break :response .{ .body = try load(loader.ctx, href, ceiling) };
        } else if (loader.load_with_encoding) |load|
            try load(loader.ctx, href, ceiling)
        else
            .{ .body = try loader.load(loader.ctx, href, ceiling) };
        return .{
            .body = try self.copyResponse(scratch, remote.body, ceiling, metadata),
            .identity = identity,
            .explicit_utf8 = remote.explicit_utf8,
        };
    }

    /// The root identity is absent for inline sheets. Repeated siblings
    /// consume distinct occurrences; only an ancestor is a cycle.
    pub fn collectImports(self: *Budget, scratch: std.mem.Allocator, body: []const u8, conditions: Conditions, loader: StylesheetLoader, identity: ?[]const u8, admitted: *std.ArrayList([]const u8)) !void {
        const load = loader.load_recovered_import orelse return error.UnsupportedStylesheetPolicy;
        const walker: ImportWalk = .{
            .scratch = scratch,
            .budget = self,
            .conditions = conditions,
            .ctx = loader.ctx,
            .load = load,
            .admitted = admitted,
        };
        if (identity) |path| return walker.collect(body, &.{path}, conditions.linked_css_byte_input);
        try walker.collect(body, &.{}, conditions.linked_css_byte_input);
    }
};

const ImportWalk = struct {
    scratch: std.mem.Allocator,
    budget: *Budget,
    conditions: Conditions,
    ctx: *anyopaque,
    load: *const fn (*anyopaque, ?[]const u8, []const u8, usize) anyerror!ImportSheet,
    admitted: *std.ArrayList([]const u8),

    fn collect(self: ImportWalk, body: []const u8, stack: []const []const u8, environment: ByteInput) !void {
        const prefs = self.conditions;
        var tail: usize = 0;
        while (try css_imports.parsePrefix(body, &tail)) |rule| {
            if (rule.supports) |expression| {
                const evidence = declaration_support.checker(prefs.reference_runtime);
                if (!try viewport_media.certifiedImportSupports(expression, evidence, prefs.reference_runtime))
                    continue;
            }
            if (rule.media.len != 0) {
                var media_scratch: [1024]u8 = undefined;
                const media = try css_imports.mediaWithoutTrivia(rule.media, &media_scratch);
                if (!try viewport_media.matchesWithReference(media, prefs.width, prefs.height, prefs.motion, prefs.color, prefs.reference_runtime))
                    continue;
            }
            if (stack.len == 5) return error.StylesheetLimit;
            const ceiling = try self.budget.responseLimit();
            const remote = try self.load(self.ctx, if (stack.len != 0) stack[stack.len - 1] else null, rule.href, ceiling);
            for (stack) |identity| if (std.mem.eql(u8, identity, remote.path)) return error.StylesheetImportCycle;
            const child = try self.budget.copyResponse(self.scratch, remote.body, ceiling, null);
            // A child can select a stronger UTF-8 encoding, but that
            // environment belongs to its subtree, not the next sibling.
            const projected = try encoding.project(child, environment, false);
            var next: [5][]const u8 = undefined;
            @memcpy(next[0..stack.len], stack);
            next[stack.len] = remote.path;
            try self.collect(child[projected.preamble_bytes..], next[0 .. stack.len + 1], projected.import_environment);
        }
        if (tail != body.len) try self.admitted.append(self.scratch, body[tail..]);
    }
};

const Fixture = struct {
    const conditions: Conditions = .{
        .width = 640,
        .height = 480,
        .motion = .no_preference,
        .color = .light,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .linked_css_byte_input = .utf8_document,
    };
    const parent = "@import 'leaf';p{color:blue}";
    const leaf = "@charset \"UTF-8\";p{color:red}";
    scratch: [128]u8 = undefined,
    calls: usize = 0,
    ceiling: usize = 0,

    fn loader(self: *Fixture) StylesheetLoader {
        return .{ .ctx = self, .load = unreachableLoad, .load_recovered_import = response };
    }

    fn unreachableLoad(_: *anyopaque, _: []const u8, _: usize) anyerror![]const u8 {
        return error.UnexpectedLoad;
    }

    fn response(ctx: *anyopaque, owner: ?[]const u8, href: []const u8, ceiling: usize) anyerror!ImportSheet {
        const self: *Fixture = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        self.ceiling = ceiling;
        const path, const body = if (std.mem.eql(u8, href, "parent"))
            .{ "/parent", parent }
        else if (std.mem.eql(u8, href, "leaf") and std.mem.eql(u8, owner orelse "", "/parent"))
            .{ "/leaf", leaf }
        else if (std.mem.eql(u8, href, "nul"))
            .{ "/nul", "x\x00" }
        else if (std.mem.eql(u8, href, "invalid"))
            .{ "/invalid", "\xff" }
        else
            return error.UnexpectedLoad;
        @memset(&self.scratch, 0);
        @memcpy(self.scratch[0..body.len], body);
        return .{ .path = path, .body = self.scratch[0..body.len] };
    }
};

test "linked and nested sheets share one budget and outlive callback scratch" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var host: Fixture = .{};
    var budget: Budget = .{ .remaining = Fixture.parent.len + Fixture.leaf.len, .occurrences_left = 2 };
    const root = try budget.loadLinked(alloc, host.loader(), false, " parent ", null);
    try std.testing.expectEqualStrings("/parent", root.identity.?);
    var sheets: std.ArrayList([]const u8) = .empty;
    try budget.collectImports(alloc, root.body, Fixture.conditions, host.loader(), root.identity, &sheets);
    try std.testing.expectEqual(@as(usize, 2), host.calls);
    try std.testing.expectEqual(Fixture.leaf.len, host.ceiling);
    try std.testing.expectEqualDeep(Budget{ .remaining = 0, .occurrences_left = 0 }, budget);
    try std.testing.expectEqual(@as(usize, 2), sheets.items.len);
    try std.testing.expectEqualStrings("p{color:red}", sheets.items[0]);
    try std.testing.expectEqualStrings("p{color:blue}", sheets.items[1]);
}

test "inactive imports cause no loads and repeated siblings count separately" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var host: Fixture = .{};
    var budget: Budget = .{ .remaining = 512, .occurrences_left = 4 };
    const css = "@import 'skip' (min-width: 700px);@import 'skip' supports(-moz-orient:horizontal);@import 'parent';@import 'parent';";
    var sheets: std.ArrayList([]const u8) = .empty;
    try budget.collectImports(alloc, css, Fixture.conditions, host.loader(), null, &sheets);
    try std.testing.expectEqual(@as(usize, 4), host.calls);
    try std.testing.expectEqual(@as(usize, 4), sheets.items.len);
    try std.testing.expectEqual(@as(usize, 0), budget.occurrences_left);
    try std.testing.expectEqualStrings(sheets.items[0], sheets.items[2]);
    try std.testing.expectEqualStrings(sheets.items[1], sheets.items[3]);
}

test "admission preserves refusal order and never loads beyond the ledger" {
    var host: Fixture = .{};
    const alloc = std.testing.allocator;
    var sheets: std.ArrayList([]const u8) = .empty;
    var budget: Budget = .{ .remaining = 0, .occurrences_left = 0 };
    try std.testing.expectError(error.InvalidStylesheetReference, budget.loadLinked(alloc, host.loader(), false, " ", null));
    try std.testing.expectError(error.StylesheetLimit, budget.loadLinked(alloc, host.loader(), false, "parent", null));
    budget.occurrences_left = 2;
    try std.testing.expectError(error.SourceLimit, budget.loadLinked(alloc, host.loader(), false, "parent", null));
    try std.testing.expectEqual(@as(usize, 0), host.calls);
    budget.remaining = 2;
    try std.testing.expectError(error.StylesheetLimit, budget.loadLinked(alloc, host.loader(), false, "parent", null));
    try std.testing.expectError(error.InvalidStylesheetEncoding, budget.loadLinked(alloc, host.loader(), false, "invalid", null));
    try std.testing.expectError(error.InvalidStylesheetEncoding, budget.loadLinked(alloc, host.loader(), false, "nul", null));
    try std.testing.expectError(error.StylesheetImportCycle, budget.collectImports(alloc, "@import 'parent';", Fixture.conditions, host.loader(), "/parent", &sheets));
    try std.testing.expectEqual(@as(usize, 0), sheets.items.len);
}
