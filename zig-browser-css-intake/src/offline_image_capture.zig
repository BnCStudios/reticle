//! Closed resource report for a single scripts-off archived paint pass.
//! Route enrollment never comes from the page. Only the trusted host can
//! provide the exact-source digest and a finite loopback status observer.
const std = @import("std");
const bg = @import("cascade").StaticBackground;
const Sha = std.crypto.hash.sha2.Sha256;

pub const rootResourcePath = bg.rootResourcePath;
pub const Status = bg.MissingStatus;
pub const max_svg_bytes: usize = 8192;
pub const SvgPin = struct { sha256: [32]u8, size: usize };
pub const PngPin = SvgPin;
pub const rgba_png_geometry = @import("rgba_png_geometry.zig");
const picture_source = @import("picture_source.zig");
pub const PicturePin = struct {
    pin: SvgPin,
    mime: picture_source.Mime,
    // Independently decoded pixel geometry (including orientation) bound
    // to this positive publisher-current digest, not a natural-size hint.
    upright: picture_source.Dimensions,
    figure_rgb: bool = false,
};
pub const PictureGeometry = struct { mime: picture_source.Mime, size: picture_source.Dimensions, figure_rgb: bool = false };
pub const jpeg_header = @import("jpeg_header.zig");
pub const InitialPicture = @import("html_picture_initial.zig");
pub const ResponsiveSizes = @import("responsive_image_sizes.zig");
pub const Responsive = @import("responsive_resource_lifecycle.zig");
pub const ResponsiveUnavailable = @import("responsive_unavailable.zig");
pub const PendingOnly = @import("pending_only_roster.zig");

/// One explicitly authorized route on the initial, scripts-off local replay.
/// Reservation is neither absence nor authenticated terminal JPEG material.
pub const Stage = struct {
    index: usize,
    phase: enum { reserve, replay } = .reserve,
    proof: ?Proof = null,

    pub const Proof = struct {
        request: Responsive.Request,
        owner: Responsive.ReserveOwner,
    };
};
/// Group membership is stricter than the ordinary replay route budget.
pub const Batch = struct {
    pub const max_owners = 12;
    indexes: [max_owners]usize,
    proofs: [max_owners]?Stage.Proof,
    count: usize,
    replaying: bool,

    /// Large grouped proof storage is opt-in. Do not reserve its twelve
    /// slots on the stack of the ordinary CLI or a single active request.
    pub noinline fn acquire(allocator: std.mem.Allocator, indexes: []const usize) !?*Batch {
        if (indexes.len < 2) return null;
        if (indexes.len > max_owners) return error.UnprovedPendingResponsiveRequest;
        for (indexes, 0..) |index, i| {
            if (index >= max_routes or std.mem.indexOfScalar(usize, indexes[0..i], index) != null)
                return error.UnprovedPendingResponsiveRequest;
        }

        const self = try allocator.create(Batch);
        // In-place initialization, never a by-value aggregate in the parent
        // frame. Only the registered prefix is ever read by batch consumers.
        self.count = indexes.len;
        self.replaying = false;
        @memcpy(self.indexes[0..indexes.len], indexes);
        for (self.proofs[0..indexes.len]) |*entry| entry.* = null;
        return self;
    }

    pub fn slot(self: *const Batch, index: usize) ?usize {
        for (self.indexes[0..self.count], 0..) |registered, at| {
            if (registered == index) return at;
        }
        return null;
    }
};

pub const Route = struct {
    path: []const u8,
    svg: ?SvgPin = null,
    png: ?PngPin = null,
    png_rgb8: bool = false,
    jpeg_header: ?SvgPin = null,
    picture: ?PicturePin = null,
    picture_geometry: ?PictureGeometry = null,
    status: ?Status = null,
    bytes: ?[]const u8 = null,
};
pub const max_routes = 32;

// Only the exact held React origin, HTML and active stylesheet may ask
// for this closed initial network-hint roster. Legacy/default callers
// retain the 32-route limit and root-path grammar.
pub const exact_react_terminal_route_count = 39;
pub const Envelope = enum { ordinary, react_terminal_v1 };
const react_terminal_transcript = "93b9c26b859a802e06bcb20a2a177fb248a12964e699bfe5dc92484d623c2a78";
const ReactImageRoster = @import("react_terminal_image_roster.zig");

pub fn exactReactOptimizerAlias(path: []const u8) ?[]const u8 {
    return ReactImageRoster.optimizerAlias(path);
}

pub fn permitsRoute(envelope: Envelope, path: []const u8) bool {
    return switch (envelope) {
        .ordinary => bg.rootResourcePath(path),
        .react_terminal_v1 => ReactImageRoster.contains(path),
    };
}

pub const Witness = struct {
    ctx: *anyopaque,
    observe: *const fn (*anyopaque, []const u8) anyerror!Status,
    observe_svg: ?*const fn (*anyopaque, []const u8, usize) anyerror![]const u8 = null,
    observe_jpeg: ?*const fn (*anyopaque, []const u8, usize) anyerror![]const u8 = null,
    observe_picture_png: ?*const fn (*anyopaque, []const u8, usize) anyerror![]const u8 = null,
    observe_png: ?*const fn (*anyopaque, []const u8, usize) anyerror![]const u8 = null,
};

pub const Transcript = struct {
    digest: Sha,

    pub fn init(origin: []const u8, document_path: []const u8, html: []const u8) Transcript {
        var result: Transcript = .{ .digest = Sha.init(.{}) };
        result.digest.update("offline-css-image-capture/v1\x00");
        result.append(origin);
        result.append(document_path);
        result.append(html);
        return result;
    }

    pub fn append(self: *Transcript, bytes: []const u8) void {
        var len: [8]u8 = undefined;
        std.mem.writeInt(u64, &len, bytes.len, .little);
        self.digest.update(&len);
        self.digest.update(bytes);
    }

    pub fn finish(self: Transcript) [32]u8 {
        var digest = self.digest;
        return digest.finalResult();
    }
};

pub const Capture = struct {
    expected: [32]u8,
    origin: []const u8,
    document_path: []const u8,
    routes: []Route,
    witness: Witness,
    envelope: Envelope = .ordinary,
    verified: bool = false,
    stage: ?*Stage = null,
    batch: ?*Batch = null,
    /// Separate serving disposition, never a selected-JPEG stage or an
    /// unavailable status. Only an explicit mixed group can own this slot.
    pending_literal_png_index: ?usize = null,
    /// Orthogonal private media proof state. Never a route/status/bytes
    /// source for the ordinary authenticated capture observer.
    pending_only: ?*PendingOnly.Roster = null,

    pub fn prepare(self: *Capture, actual: [32]u8, allocator: std.mem.Allocator) !void {
        if (self.pending_only) |owner| {
            var origin: [32]u8 = undefined;
            Sha.hash(self.origin, &origin, .{});
            if (self.stage != null or self.batch != null or self.pending_literal_png_index != null or
                self.envelope != .ordinary or self.verified or self.routes.len > max_routes or
                !std.mem.eql(u8, &owner.frame.origin, &origin) or
                !std.mem.eql(u8, &owner.frame.css_and_document, &actual) or
                !std.mem.eql(u8, &self.expected, &actual))
                return error.UnprovedBackgroundCaptureScope;
            for (self.routes) |row| {
                if (owner.hasMaterialAlias(row.path)) return error.UnprovedBackgroundCaptureScope;
            }
        }
        if (self.stage) |stage| {
            if (self.envelope != .ordinary or stage.index >= self.routes.len or
                !std.mem.eql(u8, &self.expected, &actual)) return error.UnprovedBackgroundCaptureScope;
            const row = self.routes[stage.index];
            if (row.svg != null or row.png != null or row.picture != null or row.png_rgb8)
                return error.UnprovedBackgroundCaptureScope;
            if (stage.phase == .replay) {
                // Any later rerender reuses the original immutable route
                // records. Only the verified selected JPEG is replaced.
                if (!self.verified or stage.proof == null or row.jpeg_header == null or
                    row.bytes == null) return error.UnprovedBackgroundCaptureScope;
                return;
            }
            if (self.verified or stage.proof != null) return error.UnprovedBackgroundCaptureScope;
        }
        if (self.pending_literal_png_index) |idx| try self.validateLiteralReservation(idx);
        if (self.batch) |batch| {
            if (self.stage != null or self.envelope != .ordinary or batch.count < 2 or
                batch.count > Batch.max_owners or !std.mem.eql(u8, &self.expected, &actual))
                return error.UnprovedBackgroundCaptureScope;
            var total_bytes: usize = 0;
            for (batch.indexes[0..batch.count], 0..) |idx, at| {
                if (idx >= self.routes.len or batch.slot(idx).? != at)
                    return error.UnprovedBackgroundCaptureScope;
                const row = self.routes[idx];
                if (row.svg != null or row.png != null or row.picture != null or row.png_rgb8)
                    return error.UnprovedBackgroundCaptureScope;
                if (row.jpeg_header) |pin| {
                    total_bytes = std.math.add(usize, total_bytes, pin.size) catch return error.UnprovedBackgroundCaptureScope;
                    if (total_bytes > 512 * 1024) return error.UnprovedBackgroundCaptureScope;
                }
                if (batch.replaying) {
                    if (!self.verified or row.jpeg_header == null or row.bytes == null or batch.proofs[at] == null)
                        return error.UnprovedBackgroundCaptureScope;
                } else if (self.verified or batch.proofs[at] != null) return error.UnprovedBackgroundCaptureScope;
            }
            if (batch.replaying) return;
        }
        self.verified = false;
        for (self.routes) |*row| {
            row.status = null;
            row.bytes = null;
            row.picture_geometry = null;
        }
        if (!std.mem.eql(u8, &self.expected, &actual) or self.routes.len == 0)
            return error.UnprovedBackgroundCaptureSource;
        switch (self.envelope) {
            .ordinary => if (self.routes.len > max_routes) return error.UnprovedBackgroundCaptureSource,
            .react_terminal_v1 => {
                if (self.routes.len != exact_react_terminal_route_count or !std.mem.eql(u8, self.origin, "https://react.dev") or
                    !std.mem.eql(u8, self.document_path, "/") or
                    !std.mem.eql(u8, &std.fmt.bytesToHex(actual, .lower), react_terminal_transcript))
                    return error.UnprovedBackgroundCaptureSource;
                for (self.routes, ReactImageRoster.ordered) |route, path| {
                    // The capture has unavailable responses only. Bytes
                    // supplied later need a different pinned capture.
                    if (!std.mem.eql(u8, route.path, path) or route.svg != null or route.png != null or
                        route.jpeg_header != null or route.picture != null)
                        return error.UnprovedBackgroundImageRoute;
                }
            },
        }
        const Outcome = union(enum) { missing: Status, image: []const u8, picture: PictureGeometry, reserved };
        var outcomes: [exact_react_terminal_route_count]Outcome = undefined;
        var total_picture_bytes: usize = 0;
        for (self.routes, 0..) |row, i| {
            if (!permitsRoute(self.envelope, row.path)) return error.UnprovedBackgroundImageRoute;
            if (row.svg) |pin| if (pin.size == 0 or pin.size > max_svg_bytes or self.witness.observe_svg == null)
                return error.UnprovedBackgroundImageRoute;
            if (row.png_rgb8 and row.png == null) return error.UnprovedBackgroundImageRoute;
            if (row.png) |pin| if (row.svg != null or pin.size == 0 or pin.size > bg.IndexedPng.max_input_bytes or self.witness.observe_png == null)
                return error.UnprovedBackgroundImageRoute;
            if (row.jpeg_header) |pin| if (row.svg != null or row.png != null or pin.size == 0 or pin.size > jpeg_header.max_bytes or self.witness.observe_jpeg == null)
                return error.UnprovedBackgroundImageRoute;
            if (row.picture) |entry| {
                if (row.svg != null or row.png != null or row.jpeg_header != null or entry.pin.size == 0 or
                    entry.upright.width == 0 or entry.upright.height == 0 or
                    entry.upright.width > (if (entry.figure_rgb) @as(u32, 1536) else 1024) or
                    entry.upright.height > (if (entry.figure_rgb) @as(u32, 1536) else 1024) or
                    (entry.figure_rgb and entry.mime != .png))
                    return error.UnprovedBackgroundImageRoute;
                switch (entry.mime) {
                    .png => if (entry.pin.size > rgba_png_geometry.max_bytes or self.witness.observe_picture_png == null)
                        return error.UnprovedBackgroundImageRoute,
                    .jpeg => if (entry.pin.size > jpeg_header.max_bytes or self.witness.observe_jpeg == null)
                        return error.UnprovedBackgroundImageRoute,
                }
                total_picture_bytes += entry.pin.size;
                if (total_picture_bytes > 512 * 1024) return error.UnprovedBackgroundImageRoute;
            }
            for (self.routes[0..i]) |previous| if (std.mem.eql(u8, previous.path, row.path))
                return error.UnprovedBackgroundImageRoute;
        }
        for (self.routes, 0..) |row, i| {
            outcomes[i] = if (self.reserveDisposition(i) != .required_response) .reserved else if (row.picture) |entry| measured: {
                const observe = if (entry.mime == .png) self.witness.observe_picture_png.? else self.witness.observe_jpeg.?;
                const bytes = try observe(self.witness.ctx, row.path, entry.pin.size);
                if (bytes.len != entry.pin.size) return error.UnprovedBackgroundImageOutcome;
                var sha: [32]u8 = undefined;
                Sha.hash(bytes, &sha, .{});
                if (!std.mem.eql(u8, &sha, &entry.pin.sha256)) return error.UnprovedBackgroundImageDigest;
                const actual_size: picture_source.Dimensions = switch (entry.mime) {
                    .png => size: {
                        const d = if (entry.figure_rgb) try rgba_png_geometry.measureNeutralFigureRgb(allocator, bytes) else try rgba_png_geometry.measure(allocator, bytes);
                        break :size .{ .width = d.width, .height = d.height };
                    },
                    .jpeg => size: {
                        const d = try jpeg_header.read(bytes);
                        break :size .{ .width = d.width, .height = d.height };
                    },
                };
                if (!std.meta.eql(actual_size, entry.upright)) return error.UnprovedBackgroundImageOutcome;
                break :measured .{ .picture = .{ .mime = entry.mime, .size = actual_size, .figure_rgb = entry.figure_rgb } };
            } else if (row.svg orelse row.png orelse row.jpeg_header) |pin| pinned: {
                const observer = if (row.jpeg_header != null) self.witness.observe_jpeg.? else if (row.png != null) self.witness.observe_png.? else self.witness.observe_svg.?;
                const bytes = try observer(self.witness.ctx, row.path, pin.size);
                if (bytes.len != pin.size) return error.UnprovedBackgroundImageOutcome;
                var actual_sha: [32]u8 = undefined;
                Sha.hash(bytes, &actual_sha, .{});
                if (!std.mem.eql(u8, &actual_sha, &pin.sha256)) return error.UnprovedBackgroundImageDigest;
                if (row.png != null) {
                    const decoded = if (row.png_rgb8) try bg.IndexedPng.decodeRgb8(bytes, allocator) else try bg.IndexedPng.decode(bytes, allocator);
                    decoded.free(allocator);
                }
                if (row.jpeg_header != null) _ = try jpeg_header.read(bytes);
                break :pinned .{ .image = bytes };
            } else .{ .missing = try self.witness.observe(self.witness.ctx, row.path) };
        }
        for (self.routes, outcomes[0..self.routes.len]) |*row, outcome| switch (outcome) {
            .missing => |status| row.status = status,
            .image => |bytes| row.bytes = bytes,
            .picture => |geometry| row.picture_geometry = geometry,
            .reserved => {},
        };
        self.verified = true;
    }

    fn read(raw: *const anyopaque, path: []const u8) ?Status {
        const self: *const Capture = @ptrCast(@alignCast(raw));
        if (!self.verified) return null;
        for (self.routes) |row| if (std.mem.eql(u8, path, row.path)) return row.status;
        return null;
    }

    fn readSvg(raw: *const anyopaque, path: []const u8) ?[]const u8 {
        const self: *const Capture = @ptrCast(@alignCast(raw));
        if (!self.verified) return null;
        for (self.routes) |row| if (row.svg != null and std.mem.eql(u8, path, row.path)) return row.bytes;
        return null;
    }

    fn readPng(raw: *const anyopaque, path: []const u8) ?[]const u8 {
        const self: *const Capture = @ptrCast(@alignCast(raw));
        if (!self.verified) return null;
        for (self.routes) |row| if (row.png != null and !row.png_rgb8 and std.mem.eql(u8, path, row.path)) return row.bytes;
        return null;
    }

    fn readRgb8Png(raw: *const anyopaque, path: []const u8) ?[]const u8 {
        const self: *const Capture = @ptrCast(@alignCast(raw));
        if (!self.verified) return null;
        for (self.routes) |row| if (row.png != null and row.png_rgb8 and std.mem.eql(u8, path, row.path)) return row.bytes;
        return null;
    }

    /// Reuse verified passive image bytes only for an explicitly named
    /// same-origin route; HTML src never creates new admissions.
    pub fn availableSrc(self: *const Capture, src: []const u8) ?[]const u8 {
        const path = if (std.mem.startsWith(u8, src, self.origin)) src[self.origin.len..] else src;
        return if (bg.rootResourcePath(path)) readSvg(self, path) else null;
    }

    /// Borrow only the pre-enrolled indexed PNG from the ordinary single
    /// route profile. A literal IMG provides no new resource admissions.
    pub fn availableSoleHtmlIndexedPng(self: *const Capture, src: []const u8) ?[]const u8 {
        if (self.envelope != .ordinary or self.stage != null or self.batch != null or
            self.pending_only != null or self.pending_literal_png_index != null or
            self.routes.len != 1 or !bg.rootResourcePath(src) or !std.mem.endsWith(u8, src, ".png"))
            return null;
        return readPng(self, src);
    }

    /// A held negative route is data, not a missing image fallback by
    /// itself. The image formatter separately proves the used input and
    /// the reference UA's alternate-content behavior before discharging it.
    pub fn unavailableSrc(self: *const Capture, src: []const u8) ?Status {
        const path = if (std.mem.startsWith(u8, src, self.origin)) src[self.origin.len..] else src;
        return if (bg.rootResourcePath(path)) read(self, path) else null;
    }

    /// Same ordinary verified incoming status observation, narrowed to the
    /// exact selected responsive path. No response, not-authorized response,
    /// or a pending reservation never creates settled negative evidence.
    pub fn hasSettledResponsiveUnavailable(self: *const Capture) bool {
        if (!self.verified or self.envelope != .ordinary or self.stage != null or self.batch != null or
            self.pending_only != null or self.pending_literal_png_index != null) return false;
        for (self.routes) |row| if (row.status != null and self.selectedResponsiveUnavailable(row.path) != null) return true;
        return false;
    }

    pub fn selectedResponsiveUnavailable(self: *const Capture, path: []const u8) ?ResponsiveUnavailable.Response {
        if (!self.verified or self.envelope != .ordinary or self.stage != null or self.batch != null or
            self.pending_only != null or self.pending_literal_png_index != null or !bg.rootResourcePath(path))
            return null;
        for (self.routes) |row| {
            if (!std.mem.eql(u8, row.path, path)) continue;
            if (row.jpeg_header != null or row.picture != null or row.png != null or row.svg != null or
                row.bytes != null or row.picture_geometry != null)
                return null;
            return .{ .path = row.path, .status = row.status orelse return null };
        }
        return null;
    }

    pub fn availableJpegHeader(self: *const Capture, src: []const u8) ?jpeg_header.Dimensions {
        if (!self.verified) return null;
        const path = if (std.mem.startsWith(u8, src, self.origin)) src[self.origin.len..] else src;
        if (!bg.rootResourcePath(path)) return null;
        for (self.routes) |row| {
            if (row.jpeg_header == null or !std.mem.eql(u8, path, row.path)) continue;
            return jpeg_header.read(row.bytes orelse return null) catch null;
        }
        return null;
    }

    const ReserveDisposition = enum { required_response, responsive_selection, opaque_literal_png };

    /// The capture consumer and its receipt must classify each pending
    /// route identically. This is not the responsive source selection API.
    fn reserveDisposition(self: *const Capture, index: usize) ReserveDisposition {
        if (self.reservesIndex(index)) return .responsive_selection;
        if (self.pending_literal_png_index == index) return .opaque_literal_png;
        return .required_response;
    }

    fn validateLiteralReservation(self: *const Capture, index: usize) !void {
        const group = self.batch orelse return error.UnprovedBackgroundCaptureScope;
        if (self.stage != null or self.envelope != .ordinary or group.replaying or
            group.count < 2 or group.count >= Batch.max_owners or group.slot(index) != null or index >= self.routes.len)
            return error.UnprovedBackgroundCaptureScope;
        const row = self.routes[index];
        if (row.svg != null or row.png != null or row.jpeg_header != null or row.picture != null or
            row.status != null or row.bytes != null or row.picture_geometry != null or row.png_rgb8 or
            !bg.rootResourcePath(row.path) or !std.mem.endsWith(u8, row.path, ".png"))
            return error.UnprovedBackgroundCaptureScope;
    }

    pub fn pendingLiteralPath(self: *const Capture) ?[]const u8 {
        if (self.pending_only) |owner| return owner.literalRoot();
        const index = self.pending_literal_png_index orelse return null;
        self.validateLiteralReservation(index) catch return null;
        return self.routes[index].path;
    }

    fn reservesIndex(self: *const Capture, index: usize) bool {
        if (self.stage) |stage| return stage.phase == .reserve and stage.index == index;
        if (self.batch) |group| return !group.replaying and group.slot(index) != null;
        return false;
    }

    pub fn reservationIndex(self: *const Capture, path: []const u8) ?usize {
        if (!self.verified) return null;
        for (self.routes, 0..) |row, index| {
            if (self.reservesIndex(index) and std.mem.eql(u8, path, row.path)) return index;
        }
        return null;
    }

    pub fn reservesSelected(self: *const Capture, path: []const u8) bool {
        return self.reservationIndex(path) != null;
    }

    pub fn bindReserveOwner(self: *Capture, proof: Stage.Proof) !void {
        const index = self.reservationIndex(proof.request.path()) orelse return error.UnprovedPendingResponsiveRequest;
        if (self.stage) |stage| {
            if (stage.proof != null) return error.UnprovedPendingResponsiveRequest;
            stage.proof = proof;
            return;
        }
        const group = self.batch orelse return error.UnprovedPendingResponsiveRequest;
        const at = group.slot(index) orelse return error.UnprovedPendingResponsiveRequest;
        if (group.proofs[at] != null) return error.UnprovedPendingResponsiveRequest;
        for (group.proofs[0..group.count]) |maybe| if (maybe) |known| {
            if (known.request.source_id == proof.request.source_id)
                return error.UnprovedPendingResponsiveRequest;
        };
        group.proofs[at] = proof;
    }

    fn checkedBatchJpeg(self: *const Capture, group: *const Batch, slot_index: usize, bytes: []const u8) !jpeg_header.Dimensions {
        if (slot_index >= group.count) return error.UnprovedPendingResponsiveRequest;
        const proof = group.proofs[slot_index] orelse return error.UnprovedPendingResponsiveRequest;
        const index = self.reservationIndex(proof.request.path()) orelse return error.UnprovedPendingResponsiveRequest;
        if (group.indexes[slot_index] != index) return error.UnprovedPendingResponsiveRequest;
        const pin = self.routes[index].jpeg_header orelse return error.UnprovedResponsiveImageResource;
        if (bytes.len != pin.size) return error.UnprovedBackgroundImageOutcome;
        var sha: [32]u8 = undefined;
        Sha.hash(bytes, &sha, .{});
        if (!std.mem.eql(u8, &sha, &pin.sha256)) return error.UnprovedBackgroundImageDigest;
        const dims = try jpeg_header.read(bytes);
        if (dims.width != proof.request.selected_width or dims.height == 0) return error.UnprovedResponsiveReflow;
        return dims;
    }

    pub fn inspectBatchResponse(self: *const Capture, slot_index: usize, bytes: []const u8) !jpeg_header.Dimensions {
        return self.checkedBatchJpeg(self.batch orelse return error.UnprovedPendingResponsiveRequest, slot_index, bytes);
    }

    pub fn adoptBatchResponses(self: *Capture, all: []const []const u8) !void {
        const group = self.batch orelse return error.UnprovedPendingResponsiveRequest;
        if (group.replaying or all.len != group.count) return error.UnprovedPendingResponsiveRequest;
        // Immutable complete digest verification happens before writing
        // any replayable body, so a failed owner leaves the whole capture unchanged.
        for (all, 0..) |bytes, j| _ = try self.checkedBatchJpeg(group, j, bytes);
        for (all, group.indexes[0..group.count]) |bytes, idx| self.routes[idx].bytes = bytes;
        group.replaying = true;
    }

    pub fn adoptStagedResponse(self: *Capture, request: Responsive.Request, body: []const u8) !jpeg_header.Dimensions {
        const stage = self.stage orelse return error.UnprovedPendingResponsiveRequest;
        const proof = stage.proof orelse return error.UnprovedPendingResponsiveRequest;
        if (!self.reservesSelected(request.path()) or !std.mem.eql(u8, &proof.request.digest, &request.digest))
            return error.UnprovedPendingResponsiveRequest;
        const row = &self.routes[stage.index];
        const pin = row.jpeg_header orelse return error.UnprovedResponsiveImageResource;
        if (body.len != pin.size) return error.UnprovedBackgroundImageOutcome;
        var sha: [32]u8 = undefined;
        Sha.hash(body, &sha, .{});
        if (!std.mem.eql(u8, &sha, &pin.sha256)) return error.UnprovedBackgroundImageDigest;
        const header = try jpeg_header.read(body);
        row.bytes = body;
        stage.phase = .replay;
        return header;
    }

    pub fn pictureGeometryEnabled(self: *const Capture) bool {
        if (!self.verified) return false;
        for (self.routes) |row| if (row.picture_geometry != null) return true;
        return false;
    }

    pub fn availablePictureGeometry(self: *const Capture, route: []const u8) ?PictureGeometry {
        if (!self.verified or !bg.rootResourcePath(route)) return null;
        for (self.routes) |row| if (std.mem.eql(u8, route, row.path)) {
            const geometry = row.picture_geometry orelse return null;
            return if (geometry.figure_rgb) null else geometry;
        };
        return null;
    }

    pub fn availableFigureGeometry(self: *const Capture, route: []const u8) ?picture_source.Dimensions {
        if (!self.verified or !bg.rootResourcePath(route)) return null;
        for (self.routes) |row| if (std.mem.eql(u8, route, row.path)) {
            const geometry = row.picture_geometry orelse return null;
            return if (geometry.figure_rgb and geometry.mime == .png) geometry.size else null;
        };
        return null;
    }

    pub fn receiptDigest(self: *const Capture) ![32]u8 {
        if (!self.verified) return error.UnprovedBackgroundCaptureScope;
        if (self.pending_literal_png_index) |idx| try self.validateLiteralReservation(idx);
        var digest: Transcript = .{ .digest = Sha.init(.{}) };
        const has_reserve = for (0..self.routes.len) |index| {
            if (self.reserveDisposition(index) != .required_response) break true;
        } else false;
        digest.append(if (self.pending_literal_png_index != null)
            "offline-css-image-mixed-opaque-reserve/v1"
        else if (has_reserve)
            "offline-css-image-reserve/v1"
        else
            "offline-css-image-outcome/v1");
        digest.append(&self.expected);
        for (self.routes, 0..) |row, index| {
            digest.append(row.path);
            switch (self.reserveDisposition(index)) {
                .responsive_selection => {
                    if (row.status != null or row.bytes != null or row.picture_geometry != null)
                        return error.UnprovedBackgroundImageOutcome;
                    digest.append("no-observed-response");
                    continue;
                },
                .opaque_literal_png => {
                    digest.append("opaque-literal-png/no-observed-response/v1");
                    continue;
                },
                .required_response => {},
            }
            if (row.picture) |entry| {
                const geometry = row.picture_geometry orelse return error.UnprovedBackgroundImageOutcome;
                if (row.status != null or row.bytes != null or geometry.figure_rgb != entry.figure_rgb or
                    geometry.mime != entry.mime or !std.meta.eql(geometry.size, entry.upright))
                    return error.UnprovedBackgroundImageOutcome;
                digest.append(if (entry.figure_rgb) "200/image/png;figure-rgb-geometry/v1" else if (entry.mime == .png) "200/image/png;picture-geometry/v1" else "200/image/jpeg;picture-geometry/v1");
                digest.append(&entry.pin.sha256);
                var dimensions: [12]u8 = undefined;
                std.mem.writeInt(u32, dimensions[0..4], entry.upright.width, .little);
                std.mem.writeInt(u32, dimensions[4..8], entry.upright.height, .little);
                std.mem.writeInt(u32, dimensions[8..12], @intCast(entry.pin.size), .little);
                digest.append(&dimensions);
            } else if (row.svg orelse row.png orelse row.jpeg_header) |pin| {
                const body = row.bytes orelse return error.UnprovedBackgroundImageOutcome;
                if (row.status != null or row.picture_geometry != null or body.len != pin.size)
                    return error.UnprovedBackgroundImageOutcome;
                digest.append(if (row.jpeg_header != null) "200/image/jpeg;header-only" else if (row.png_rgb8) "200/image/png;rgb8-background/v1" else if (row.png != null) "200/image/png" else "200/image/svg+xml");
                digest.append(&pin.sha256);
            } else {
                const status = row.status orelse return error.UnprovedBackgroundImageOutcome;
                if (row.bytes != null or row.picture_geometry != null) return error.UnprovedBackgroundImageOutcome;
                digest.append(&.{@backingInt(status)});
            }
        }
        return digest.finish();
    }

    pub fn query(self: *const Capture) bg.OfflineImages {
        return .{ .ctx = self, .read = read, .svg = readSvg, .png = readPng, .rgb8_png = readRgb8Png };
    }
};

test "exact React terminal envelope authorizes no reordered, altered or wrong-origin observations" {
    const WitnessCount = struct {
        fn observe(raw: *anyopaque, _: []const u8) !Status {
            const count: *usize = @ptrCast(@alignCast(raw));
            count.* += 1;
            return .not_found;
        }
    };
    var count: usize = 0;
    var digest: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&digest, react_terminal_transcript);
    var recorded: [exact_react_terminal_route_count]Route = undefined;
    for (&recorded, ReactImageRoster.ordered) |*slot, path| slot.* = .{ .path = path };
    var capture: Capture = .{
        .expected = digest,
        .origin = "https://react.dev",
        .document_path = "/",
        .routes = &recorded,
        .witness = .{ .ctx = &count, .observe = WitnessCount.observe },
        .envelope = .react_terminal_v1,
    };
    var wrong = digest;
    wrong[0] ^= 1;
    try std.testing.expectError(error.UnprovedBackgroundCaptureSource, capture.prepare(wrong, std.testing.allocator));
    try std.testing.expectEqual(@as(usize, 0), count);
    const first = recorded[0].path;
    recorded[0].path = recorded[1].path;
    recorded[1].path = first;
    try std.testing.expectError(error.UnprovedBackgroundImageRoute, capture.prepare(digest, std.testing.allocator));
    try std.testing.expectEqual(@as(usize, 0), count);
    recorded[1].path = recorded[0].path;
    recorded[0].path = first;
    capture.envelope = .ordinary;
    try std.testing.expectError(error.UnprovedBackgroundCaptureSource, capture.prepare(digest, std.testing.allocator));
    try std.testing.expectEqual(@as(usize, 0), count);
    capture.envelope = .react_terminal_v1;
    capture.origin = "https://another.invalid";
    try std.testing.expectError(error.UnprovedBackgroundCaptureSource, capture.prepare(digest, std.testing.allocator));
    try std.testing.expectEqual(@as(usize, 0), count);
    capture.origin = "https://react.dev";
    try capture.prepare(digest, std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 39), count);
    try std.testing.expect(capture.verified);
}

test "pending responsive group allocation happens only after bounded distinct admission" {
    var guarded = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    const allocator = guarded.allocator();
    try std.testing.expectEqual(@as(?*Batch, null), try Batch.acquire(allocator, &.{}));
    try std.testing.expectEqual(@as(?*Batch, null), try Batch.acquire(allocator, &.{7}));
    try std.testing.expectError(error.UnprovedPendingResponsiveRequest, Batch.acquire(allocator, &.{ 7, 7 }));
    try std.testing.expectError(error.UnprovedPendingResponsiveRequest, Batch.acquire(allocator, &.{ 7, max_routes }));
    var too_many: [Batch.max_owners + 1]usize = undefined;
    for (&too_many, 0..) |*index, at| index.* = at;
    try std.testing.expectError(error.UnprovedPendingResponsiveRequest, Batch.acquire(allocator, &too_many));
    try std.testing.expect(!guarded.has_induced_failure);

    try std.testing.expectError(error.OutOfMemory, Batch.acquire(allocator, &.{ 7, 1 }));
    try std.testing.expect(guarded.has_induced_failure);
    const group = (try Batch.acquire(std.testing.allocator, &.{ 7, 1 })).?;
    defer std.testing.allocator.destroy(group);
    try std.testing.expectEqual(@as(usize, 2), group.count);
    try std.testing.expectEqualSlices(usize, &.{ 7, 1 }, group.indexes[0..group.count]);
    try std.testing.expect(!group.replaying);
    try std.testing.expect(group.proofs[0] == null and group.proofs[1] == null);
    try std.testing.expectEqual(@as(?usize, 1), group.slot(1));
    try std.testing.expectEqual(@as(?usize, null), group.slot(2));
}

test "literal reserve stays typed in preparation and receipt without invented status" {
    const Lab = struct {
        calls: usize = 0,

        fn observe(raw: *anyopaque, path: []const u8) !Status {
            const self: *@This() = @ptrCast(@alignCast(raw));
            if (!std.mem.eql(u8, path, "/observed.svg") and !std.mem.eql(u8, path, "/owned.png"))
                return error.UnexpectedTestObservation;
            self.calls += 1;
            return .not_found;
        }
    };
    const group = (try Batch.acquire(std.testing.allocator, &.{ 0, 1 })).?;
    defer std.testing.allocator.destroy(group);
    var obs: Lab = .{};
    var routes = [_]Route{ .{ .path = "/one.jpg" }, .{ .path = "/two.jpg" }, .{ .path = "/owned.png" }, .{ .path = "/observed.svg" } };
    var capture: Capture = .{
        .expected = @splat(7),
        .origin = "https://capture-owner.invalid",
        .document_path = "/",
        .routes = &routes,
        .witness = .{ .ctx = &obs, .observe = Lab.observe },
        .batch = group,
        .pending_literal_png_index = 2,
    };
    try std.testing.expectError(error.UnprovedBackgroundCaptureScope, capture.receiptDigest());
    try capture.prepare(@splat(7), std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), obs.calls);
    try std.testing.expectEqual(@as(?usize, null), capture.reservationIndex("/owned.png"));
    try std.testing.expectEqualStrings("/owned.png", capture.pendingLiteralPath().?);
    try std.testing.expect(routes[2].status == null and routes[2].bytes == null and routes[2].picture_geometry == null);
    try std.testing.expectEqual([_]u8{ 0x3c, 0xf2, 0x02, 0xc5, 0xf8, 0xf0, 0xc5, 0xa3, 0x8f, 0xb7, 0xd9, 0xb3, 0x5c, 0x65, 0x28, 0x44, 0x2e, 0x78, 0x02, 0x51, 0x04, 0xc5, 0x0e, 0xe9, 0x4c, 0x83, 0x72, 0x45, 0xfc, 0xbe, 0x3d, 0xb3 }, try capture.receiptDigest());

    routes[3].status = null;
    try std.testing.expectError(error.UnprovedBackgroundImageOutcome, capture.receiptDigest());
    routes[3].status = .not_found;
    routes[2].status = .not_found;
    try std.testing.expectError(error.UnprovedBackgroundCaptureScope, capture.receiptDigest());
    routes[2].status = null;
    capture.pending_literal_png_index = 1;
    try std.testing.expectError(error.UnprovedBackgroundCaptureScope, capture.receiptDigest());

    capture.pending_literal_png_index = null;
    capture.verified = false; // independently repeat the old supported roster.
    obs.calls = 0;
    try capture.prepare(@splat(7), std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), obs.calls);
    try std.testing.expectEqual([_]u8{ 0xec, 0xe9, 0x04, 0x1a, 0x42, 0x47, 0x9f, 0xbb, 0x6f, 0x04, 0x08, 0x9b, 0x43, 0x63, 0x1f, 0x66, 0x5c, 0x6e, 0x30, 0xe3, 0xf3, 0x52, 0x64, 0x67, 0xaf, 0x82, 0xaf, 0x74, 0x7a, 0x16, 0xb6, 0x69 }, try capture.receiptDigest());
}
