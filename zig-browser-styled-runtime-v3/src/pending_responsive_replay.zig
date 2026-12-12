//! Exact, scripts-off replay only. Layout/paint runs privately first and
//! produces the native owner evidence. A single Sluice GET decides whether
//! it may leave the host at the synchronous, in-flight sampling point.
const std = @import("std");
const paint = @import("painter");
const transport = @import("transport");
const capture = paint.OfflineImageCapture;
const responsive = capture.Responsive;
const Sha = std.crypto.hash.sha2.Sha256;

const max_svg_bytes = 4 * 1024 * 1024;
const schema = "zig-styled-browser/responsive-in-flight/1";

pub const Input = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    port: u16,
    html: []const u8,
    options: @TypeOf(paint.default_options),
    preferences: paint.Preferences,
    loader: paint.StylesheetLoader,
    fonts: ?*const paint.TrustedFonts,
    output: *std.Io.Writer,
};

const Host = struct {
    input: Input,
    native: capture.Stage.Proof,
    svg: []const u8,
    wire: ?responsive.Issued = null,
    header: ?responsive.Header = null,
    txn: ?responsive.Transaction = null,
    complete: ?responsive.ReflowProof = null,
    lease: ?responsive.Digest = null,

    fn observer(self: *const Host) responsive.Observer {
        return .{ .ctx = self, .issuedPending = readIssued, .observedHeader = readHeader };
    }

    fn readIssued(raw: *const anyopaque, key: responsive.Digest) ?responsive.Issued {
        const self: *const Host = @ptrCast(@alignCast(raw));
        if (self.header != null or !std.mem.eql(u8, &key, &self.native.request.digest)) return null;
        return self.wire;
    }

    fn readHeader(raw: *const anyopaque, key: responsive.Digest, after: u64) ?responsive.Header {
        const self: *const Host = @ptrCast(@alignCast(raw));
        const observed = self.header orelse return null;
        if (after >= observed.sequence or !std.mem.eql(u8, &key, &observed.request_digest)) return null;
        return observed;
    }

    fn attest(raw: *const anyopaque, ticket: responsive.ReflowTicket) ?responsive.ReflowProof {
        const self: *const Host = @ptrCast(@alignCast(raw));
        const actual = self.complete orelse return null;
        return if (std.meta.eql(ticket, actual.ticket)) actual else null;
    }

    fn pending(raw: *anyopaque, sample: transport.PendingJpegSample) !void {
        const self: *Host = @ptrCast(@alignCast(raw));
        if (self.lease != null or self.wire != null or self.header != null)
            return error.UnprovedPendingResponsiveRequest;
        const proof = self.native;
        var paint_digest: responsive.Digest = undefined;
        Sha.hash(self.svg, &paint_digest, .{});
        const geometry = try responsive.Transaction.proveReserve(proof.request, proof.owner);
        var hash = Sha.init(.{});
        var encoded: [35]u8 = undefined;
        std.mem.writeInt(i128, encoded[0..16], sample.taken_ns, .little);
        std.mem.writeInt(u16, encoded[16..18], self.input.port, .little);
        std.mem.writeInt(i32, encoded[18..22], geometry.bound.left, .little);
        std.mem.writeInt(i32, encoded[22..26], geometry.bound.top, .little);
        std.mem.writeInt(i32, encoded[26..30], geometry.bound.right, .little);
        std.mem.writeInt(i32, encoded[30..34], geometry.bound.bottom, .little);
        encoded[34] = @intFromBool(geometry.fallback);
        hash.update("loopback-responsive-in-flight-native-paint/v1\x00");
        hash.update(&proof.request.digest);
        hash.update(&paint_digest);
        hash.update(&encoded);
        const lease = hash.finalResult();
        self.wire = .{ .request_digest = proof.request.digest, .sequence = 1, .observation_digest = lease };
        self.txn = try responsive.Transaction.adopt(proof.request, self.observer(), 1);
        const stage = try self.txn.?.project(self.observer(), proof.owner);
        try writeEvent(self.input.output, .{
            .schema = schema,
            .state = "in_flight_aperture",
            .layout_generation = @as(u64, 1),
            .request_sha256 = std.fmt.bytesToHex(proof.request.digest, .lower),
            .lease_sha256 = std.fmt.bytesToHex(lease, .lower),
            .native_paint_sha256 = std.fmt.bytesToHex(paint_digest, .lower),
            .document_sha256 = std.fmt.bytesToHex(proof.request.document, .lower),
            .capture_sha256 = std.fmt.bytesToHex(proof.request.captured_css_and_document, .lower),
            .source_owner = proof.request.source_id,
            .viewport = proof.request.viewport,
            .sample_awake_ns = sample.taken_ns,
            .upper_bound_px64 = stage.upper_bound,
            .reserve_is_fallback = stage.author_reserve_is_fallback,
            .svg = self.svg,
        });
        self.lease = lease;
    }

    fn block(self: *Host, reason: anyerror) !void {
        self.wire = null;
        if (self.txn) |*txn| txn.state = .blocked;
        const lease = self.lease orelse return reason;
        try writeEvent(self.input.output, .{
            .schema = schema,
            .state = "blocked",
            .invalidates_layout_generation = @as(u64, 1),
            .request_sha256 = std.fmt.bytesToHex(self.native.request.digest, .lower),
            .lease_sha256 = std.fmt.bytesToHex(lease, .lower),
            .reason = @errorName(reason),
        });
    }

    fn invalidate(self: *Host, request: responsive.Request, digest: responsive.Digest, dims: capture.jpeg_header.Dimensions) !?responsive.ReflowTicket {
        self.wire = null;
        self.header = .{ .request_digest = request.digest, .sequence = 2, .response_digest = digest, .dimensions = dims };
        if (self.txn) |*txn| {
            // This is emitted before any native layout rerun. Downstream may
            // no longer use generation 1 even if layout or raster later fail.
            const lease = self.lease orelse return error.UnprovedPendingResponsiveRequest;
            try writeEvent(self.input.output, .{
                .schema = schema,
                .state = "reflow_required",
                .invalidates_layout_generation = @as(u64, 1),
                .request_sha256 = std.fmt.bytesToHex(request.digest, .lower),
                .lease_sha256 = std.fmt.bytesToHex(lease, .lower),
                .response_sha256 = std.fmt.bytesToHex(digest, .lower),
                .observed_width = dims.width,
                .observed_height = dims.height,
            });
            return try txn.observeLate(self.observer(), 2);
        }
        if (dims.width != request.selected_width) return error.UnprovedResponsiveReflow;
        return null;
    }
};

fn writeEvent(output: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{ .emit_null_optional_fields = false }, output);
    try output.writeByte('\n');
    try output.flush();
}

pub fn run(input: Input) !void {
    const images = input.preferences.offline_images orelse return error.UnprovedBackgroundCaptureScope;
    const stage = images.stage orelse return error.UnprovedBackgroundCaptureScope;
    if (stage.phase != .reserve or !input.preferences.fragmentless_initial_snapshot)
        return error.UnprovedBackgroundCaptureScope;
    var provisional: std.Io.Writer.Allocating = .init(input.allocator);
    defer provisional.deinit();
    var certificate: paint.Certification = .{};
    try paint.snapshotWithTrustedFonts(input.allocator, input.html, input.options, input.preferences, input.loader, &certificate, input.fonts, &provisional.writer);
    const proof = stage.proof orelse return error.UnprovedPendingResponsiveRequest;
    const svg = provisional.written();
    if (svg.len == 0 or svg.len > max_svg_bytes or !std.mem.startsWith(u8, svg, "<svg"))
        return error.UnprovedPendingResponsiveGeometry;

    var host: Host = .{ .input = input, .native = proof, .svg = svg };
    const pin = images.routes[stage.index].jpeg_header;
    const bytes = if (pin) |value| try input.allocator.alloc(u8, value.size) else null;
    defer if (bytes) |owned| input.allocator.free(owned);
    const received = transport.observeStagedJpeg(input.io, input.port, proof.request.path(), bytes, .{
        .ctx = &host,
        .publish = Host.pending,
    }) catch |err| return host.block(err);
    const dims = images.adoptStagedResponse(proof.request, received) catch |err| return host.block(err);
    const ticket = host.invalidate(proof.request, pin.?.sha256, dims) catch |err| return host.block(err);

    // A fresh canonical render with the original HTML and original cached
    // CSS, binding the verified real response. This is not incumbent frame
    // mutation. No second request is permitted by the frozen loader.
    var settled: std.Io.Writer.Allocating = .init(input.allocator);
    defer settled.deinit();
    certificate = .{};
    paint.snapshotWithTrustedFonts(input.allocator, input.html, input.options, input.preferences, input.loader, &certificate, input.fonts, &settled.writer) catch |err| return host.block(err);

    const Settled = struct {
        schema: []const u8,
        svg: []const u8,
        certificate: struct { scope: []const u8, source_sha256: []const u8, document_sha256: []const u8 },
    };
    const parsed = std.json.parseFromSlice(Settled, input.allocator, settled.written(), .{ .ignore_unknown_fields = true }) catch |err| return host.block(err);
    defer parsed.deinit();
    const final = parsed.value;
    const document_hex = std.fmt.bytesToHex(proof.request.document, .lower);
    if (!std.mem.eql(u8, final.schema, "zig-styled-browser/1") or
        !std.mem.eql(u8, final.certificate.document_sha256, &document_hex) or
        !std.mem.eql(u8, final.certificate.source_sha256, &certificate.source_sha256) or
        final.svg.len == 0 or final.svg.len > max_svg_bytes or !std.mem.startsWith(u8, final.svg, "<svg"))
        return host.block(error.UnprovedResponsiveReflow);
    var canonical: responsive.Digest = undefined;
    Sha.hash(settled.written(), &canonical, .{});
    if (ticket) |observed| {
        const txn = &host.txn.?;
        host.complete = .{ .ticket = observed, .document = proof.request.document, .captured_css_and_document = proof.request.captured_css_and_document, .source_id = proof.request.source_id, .native_receipt_digest = canonical };
        txn.finishReflow(observed, .{ .native = .{ .ctx = &host, .certifyComplete = Host.attest } }) catch |err| return host.block(err);
    }
    var final_paint_hash: responsive.Digest = undefined;
    Sha.hash(final.svg, &final_paint_hash, .{});
    try writeEvent(input.output, .{
        .schema = schema,
        .state = "native_initial_reflow",
        .layout_generation = @as(u64, if (ticket != null) 2 else 1),
        .request_sha256 = std.fmt.bytesToHex(proof.request.digest, .lower),
        .lease_sha256 = if (host.lease) |lease| std.fmt.bytesToHex(lease, .lower) else null,
        .native_snapshot_sha256 = std.fmt.bytesToHex(canonical, .lower),
        .native_paint_sha256 = std.fmt.bytesToHex(final_paint_hash, .lower),
        .source_sha256 = final.certificate.source_sha256,
        .document_sha256 = document_hex,
        .svg = final.svg,
    });
}

// Only this bounded two-pass replay retains CSS. The copy owns immutable
// bytes so that a later reflow never performs another stylesheet GET.
pub const ReplayCss = struct {
    const Entry = struct { href: []const u8, bytes: []const u8 };
    capture: *paint.OfflineImageCapture.Capture,
    ctx: *anyopaque,
    fetch: @FieldType(paint.StylesheetLoader, "load"),
    allocator: std.mem.Allocator,
    entries: [paint.max_expanded_captured_linked_stylesheets]Entry = undefined,
    count: usize = 0,

    pub fn load(raw: *anyopaque, href: []const u8, remaining: usize) ![]const u8 {
        const self: *ReplayCss = @ptrCast(@alignCast(raw));
        const ready = if (self.capture.stage) |stage| stage.phase == .replay else self.capture.batch.?.replaying;
        if (ready) {
            for (self.entries[0..self.count]) |row| {
                if (!std.mem.eql(u8, href, row.href)) continue;
                if (row.bytes.len > remaining) return error.StylesheetLimit;
                return row.bytes;
            }
            return error.UnlistedCaptureStylesheet;
        }
        if (self.count == self.entries.len) return error.InvalidCaptureStylesheetIdentity;
        for (self.entries[0..self.count]) |prior| if (std.mem.eql(u8, href, prior.href))
            return error.DuplicateCaptureStylesheetRoute;
        const bytes = try self.fetch(self.ctx, href, remaining);
        self.entries[self.count] = .{ .href = try self.allocator.dupe(u8, href), .bytes = try self.allocator.dupe(u8, bytes) };
        self.count += 1;
        return bytes;
    }
};
