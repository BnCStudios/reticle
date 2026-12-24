const std = @import("std");
const assert = std.debug.assert;

pub const max_headers_default: usize = 128;
pub const max_header_name_bytes: usize = 256;
pub const max_header_value_bytes: usize = 8192;
pub const max_header_block_bytes_default: usize = 64 * 1024;
pub const max_status_line_bytes: usize = 1024;
pub const max_request_target_bytes: usize = 4096;

pub const WireError = error{
    IncompleteHeaderBlock,
    ResponseHeadersTooLarge,
    RequestHeadersTooLarge,
    InvalidStatusLine,
    InvalidRequestLine,
    InvalidHeaderName,
    InvalidHeaderValue,
    ObsFoldRejected,
    TooManyHeaders,
    InvalidContentLength,
    InvalidTransferEncoding,
    ConflictingFraming,
    MissingHostHeader,
    DuplicateHostHeader,
    InvalidH2Preface,
    IncompleteFrameHeader,
    IncompleteFramePayload,
    FrameSizeError,
    ProtocolError,
    InvalidHpackEncoding,
    HeaderListTooLarge,
    InvalidPseudoHeader,
    UppercaseHeaderName,
    OutOfMemory,
};

pub const HeaderView = struct {
    name: []const u8,
    value: []const u8,
};

pub const OwnedHeader = struct {
    name: []u8,
    value: []u8,

    pub fn deinit(self: *OwnedHeader, allocator: std.mem.Allocator) void {
        if (self.name.len > 0) allocator.free(self.name);
        if (self.value.len > 0) allocator.free(self.value);
        self.name = &.{};
        self.value = &.{};
    }
};

/// RFC 9110 §5.6.2 `tchar` validation for HTTP header field names and methods.
pub fn isValidToken(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |ch| {
        const ok = std.ascii.isAlphanumeric(ch) or switch (ch) {
            '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => true,
            else => false,
        };
        if (!ok) return false;
    }
    return true;
}

/// RFC 9110 §5.5 field-value validation: printable ASCII, obs-text (0x80..0xff), SP, or HTAB.
/// Rejects NUL, bare CR, bare LF, and control characters.
pub fn isValidHeaderValue(s: []const u8) bool {
    for (s) |ch| {
        if (ch == '\t' or (ch >= 0x20 and ch != 0x7f)) continue;
        return false;
    }
    return true;
}

pub const http1 = struct {
    pub const ParseOptions = struct {
        max_header_bytes: usize = max_header_block_bytes_default,
        max_headers: usize = max_headers_default,
        reject_te_and_cl: bool = true,
    };

    pub const ParsedResponseHead = struct {
        version_minor: u8,
        status: u16,
        headers: []HeaderView,
        content_length: ?usize,
        has_transfer_encoding: bool,
        is_chunked: bool,
        header_block_bytes: usize,
    };

    pub const ParsedRequestHead = struct {
        method: []const u8,
        target: []const u8,
        version_minor: u8,
        headers: []HeaderView,
        host: ?[]const u8,
        content_length: ?usize,
        has_transfer_encoding: bool,
        is_chunked: bool,
        header_block_bytes: usize,
    };

    /// Strictly parses an HTTP/1.x response head terminated by `\r\n\r\n`.
    /// Rejects bare CR/LF, obs-fold, whitespace before `:`, header floods,
    /// conflicting `Content-Length`, malformed `Transfer-Encoding`, and
    /// `Transfer-Encoding` + `Content-Length` smuggling combinations.
    pub fn parseResponseHead(
        raw: []const u8,
        out_headers: []HeaderView,
        opts: ParseOptions,
    ) WireError!ParsedResponseHead {
        const header_end = try findHeaderEnd(raw, opts.max_header_bytes, true);
        const hdr_bytes = raw[0..header_end];
        const block_bytes = header_end + 4;

        var lines = std.mem.splitSequence(u8, hdr_bytes, "\r\n");
        const status_line = lines.next() orelse return error.InvalidStatusLine;
        if (status_line.len == 0 or status_line.len > max_status_line_bytes) return error.InvalidStatusLine;
        if (containsBareCrOrLf(status_line)) return error.InvalidStatusLine;

        const parsed_status = parseStrictStatusLine(status_line) orelse return error.InvalidStatusLine;

        const hdr_res = try parseHeaderLines(&lines, out_headers, opts, false);

        return .{
            .version_minor = parsed_status.minor,
            .status = parsed_status.status,
            .headers = out_headers[0..hdr_res.count],
            .content_length = hdr_res.content_length,
            .has_transfer_encoding = hdr_res.has_transfer_encoding,
            .is_chunked = hdr_res.is_chunked,
            .header_block_bytes = block_bytes,
        };
    }

    /// Strictly parses an HTTP/1.x request head terminated by `\r\n\r\n`.
    pub fn parseRequestHead(
        raw: []const u8,
        out_headers: []HeaderView,
        opts: ParseOptions,
    ) WireError!ParsedRequestHead {
        const header_end = try findHeaderEnd(raw, opts.max_header_bytes, false);
        const hdr_bytes = raw[0..header_end];
        const block_bytes = header_end + 4;

        var lines = std.mem.splitSequence(u8, hdr_bytes, "\r\n");
        const req_line = lines.next() orelse return error.InvalidRequestLine;
        if (req_line.len == 0 or req_line.len > max_request_target_bytes + 32) return error.InvalidRequestLine;
        if (containsBareCrOrLf(req_line)) return error.InvalidRequestLine;

        const parsed_req = parseStrictRequestLine(req_line) orelse return error.InvalidRequestLine;
        const hdr_res = try parseHeaderLines(&lines, out_headers, opts, true);

        if (parsed_req.minor >= 1 and hdr_res.host == null) {
            return error.MissingHostHeader;
        }

        return .{
            .method = parsed_req.method,
            .target = parsed_req.target,
            .version_minor = parsed_req.minor,
            .headers = out_headers[0..hdr_res.count],
            .host = hdr_res.host,
            .content_length = hdr_res.content_length,
            .has_transfer_encoding = hdr_res.has_transfer_encoding,
            .is_chunked = hdr_res.is_chunked,
            .header_block_bytes = block_bytes,
        };
    }

    const HeaderScanResult = struct {
        count: usize,
        host: ?[]const u8,
        content_length: ?usize,
        has_transfer_encoding: bool,
        is_chunked: bool,
    };

    fn parseHeaderLines(
        lines: *std.mem.SplitIterator(u8, .sequence),
        out_headers: []HeaderView,
        opts: ParseOptions,
        check_host: bool,
    ) WireError!HeaderScanResult {
        const max_hdrs = @min(opts.max_headers, out_headers.len);
        var count: usize = 0;
        var host: ?[]const u8 = null;
        var content_length: ?usize = null;
        var has_te = false;
        var is_chunked = false;

        while (lines.next()) |line| {
            if (line.len == 0) continue;
            if (containsBareCrOrLf(line)) return error.InvalidHeaderValue;
            if (line[0] == ' ' or line[0] == '\t') return error.ObsFoldRejected;

            const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.InvalidHeaderName;
            const name = line[0..colon];
            if (name.len == 0 or name.len > max_header_name_bytes) return error.InvalidHeaderName;
            // RFC 9112 §5.1: no whitespace allowed between field-name and colon.
            if (!isValidToken(name)) return error.InvalidHeaderName;

            const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
            if (value.len > max_header_value_bytes) return error.InvalidHeaderValue;
            if (!isValidHeaderValue(value)) return error.InvalidHeaderValue;

            if (count >= max_hdrs) return error.TooManyHeaders;
            out_headers[count] = .{ .name = name, .value = value };
            count += 1;

            if (check_host and std.ascii.eqlIgnoreCase(name, "host")) {
                if (host != null) return error.DuplicateHostHeader;
                if (value.len == 0) return error.InvalidHeaderValue;
                host = value;
            } else if (std.ascii.eqlIgnoreCase(name, "content-length")) {
                content_length = try parseStrictContentLength(content_length, value);
            } else if (std.ascii.eqlIgnoreCase(name, "transfer-encoding")) {
                const te = try parseTransferEncoding(has_te, is_chunked, value);
                has_te = true;
                is_chunked = te.is_chunked;
            }
        }

        if (opts.reject_te_and_cl and has_te and content_length != null) {
            return error.ConflictingFraming;
        }

        return .{
            .count = count,
            .host = host,
            .content_length = content_length,
            .has_transfer_encoding = has_te,
            .is_chunked = is_chunked,
        };
    }

    fn findHeaderEnd(raw: []const u8, max_bytes: usize, is_response: bool) WireError!usize {
        const search_len = @min(raw.len, max_bytes);
        if (std.mem.indexOf(u8, raw[0..search_len], "\r\n\r\n")) |idx| {
            if (idx + 4 > max_bytes) {
                return if (is_response) error.ResponseHeadersTooLarge else error.RequestHeadersTooLarge;
            }
            return idx;
        }
        if (raw.len >= max_bytes) {
            return if (is_response) error.ResponseHeadersTooLarge else error.RequestHeadersTooLarge;
        }
        return error.IncompleteHeaderBlock;
    }

    fn containsBareCrOrLf(s: []const u8) bool {
        for (s) |ch| {
            if (ch == '\r' or ch == '\n') return true;
        }
        return false;
    }

    const StatusLineResult = struct {
        minor: u8,
        status: u16,
    };

    fn parseStrictStatusLine(line: []const u8) ?StatusLineResult {
        // RFC 9112 §4: HTTP-version SP status-code [ SP reason-phrase ]
        if (line.len < 12) return null;
        if (!std.mem.startsWith(u8, line, "HTTP/1.")) return null;
        const minor_ch = line[7];
        if (minor_ch != '0' and minor_ch != '1') return null;
        if (line[8] != ' ') return null;
        const code_slice = line[9..12];
        for (code_slice) |c| if (!std.ascii.isDigit(c)) return null;
        if (line.len > 12 and line[12] != ' ') return null;
        const code = std.fmt.parseInt(u16, code_slice, 10) catch return null;
        if (code < 100 or code > 599) return null;
        if (line.len > 13 and !isValidHeaderValue(line[13..])) return null;
        return .{ .minor = minor_ch - '0', .status = code };
    }

    const RequestLineResult = struct {
        method: []const u8,
        target: []const u8,
        minor: u8,
    };

    fn parseStrictRequestLine(line: []const u8) ?RequestLineResult {
        const sp1 = std.mem.indexOfScalar(u8, line, ' ') orelse return null;
        const method = line[0..sp1];
        if (!isValidToken(method)) return null;

        const rest = line[sp1 + 1 ..];
        const sp2 = std.mem.indexOfScalar(u8, rest, ' ') orelse return null;
        const target = rest[0..sp2];
        if (target.len == 0 or target.len > max_request_target_bytes) return null;
        for (target) |ch| {
            if (ch <= 0x20 or ch >= 0x7f) return null;
        }

        const version = rest[sp2 + 1 ..];
        if (version.len != 8 or !std.mem.startsWith(u8, version, "HTTP/1.")) return null;
        const minor_ch = version[7];
        if (minor_ch != '0' and minor_ch != '1') return null;

        return .{
            .method = method,
            .target = target,
            .minor = minor_ch - '0',
        };
    }

    pub fn parseStrictContentLength(existing: ?usize, raw_value: []const u8) WireError!usize {
        var result: ?usize = existing;
        var parts = std.mem.splitScalar(u8, raw_value, ',');
        var saw_any = false;
        while (parts.next()) |part_raw| {
            const part = std.mem.trim(u8, part_raw, " \t");
            if (part.len == 0) return error.InvalidContentLength;
            for (part) |ch| {
                if (!std.ascii.isDigit(ch)) return error.InvalidContentLength;
            }
            const parsed = std.fmt.parseInt(usize, part, 10) catch return error.InvalidContentLength;
            if (result) |prev| {
                if (prev != parsed) return error.InvalidContentLength;
            } else {
                result = parsed;
            }
            saw_any = true;
        }
        if (!saw_any) return error.InvalidContentLength;
        return result.?;
    }

    const TeParseResult = struct {
        is_chunked: bool,
    };

    fn parseTransferEncoding(already_had_te: bool, already_chunked: bool, raw_value: []const u8) WireError!TeParseResult {
        _ = already_had_te;
        var chunked = already_chunked;
        var saw_any = false;
        var parts = std.mem.splitScalar(u8, raw_value, ',');
        while (parts.next()) |part_raw| {
            const coding = std.mem.trim(u8, part_raw, " \t");
            if (coding.len == 0) return error.InvalidTransferEncoding;
            saw_any = true;
            // RFC 9112 §6.3: chunked must only appear once and must be the final transfer coding.
            if (chunked) return error.InvalidTransferEncoding;
            if (std.ascii.eqlIgnoreCase(coding, "chunked")) {
                chunked = true;
            } else if (std.ascii.eqlIgnoreCase(coding, "gzip") or
                std.ascii.eqlIgnoreCase(coding, "x-gzip") or
                std.ascii.eqlIgnoreCase(coding, "deflate") or
                std.ascii.eqlIgnoreCase(coding, "compress"))
            {
                // Valid transfer coding prior to chunked.
            } else {
                return error.InvalidTransferEncoding;
            }
        }
        if (!saw_any) return error.InvalidTransferEncoding;
        return .{ .is_chunked = chunked };
    }
};

pub const http2 = struct {
    pub const connection_preface = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";
    pub const frame_header_bytes: usize = 9;
    pub const min_max_frame_size: u24 = 16384;
    pub const max_max_frame_size: u24 = 16_777_215;

    pub const flag_end_stream: u8 = 0x01;
    pub const flag_ack: u8 = 0x01;
    pub const flag_end_headers: u8 = 0x04;
    pub const flag_padded: u8 = 0x08;
    pub const flag_priority: u8 = 0x20;

    pub const FrameType = enum(u8) {
        data = 0x00,
        headers = 0x01,
        priority = 0x02,
        rst_stream = 0x03,
        settings = 0x04,
        push_promise = 0x05,
        ping = 0x06,
        goaway = 0x07,
        window_update = 0x08,
        continuation = 0x09,
        _,
    };

    pub const Limits = struct {
        max_frame_size: u24 = min_max_frame_size,
        max_settings_entries: usize = 64,
        max_headers: usize = max_headers_default,
        max_header_list_bytes: usize = 32 * 1024,
    };

    pub const FrameHeader = struct {
        length: u24,
        frame_type: FrameType,
        flags: u8,
        stream_id: u31,
    };

    pub const SettingEntry = struct {
        id: u16,
        value: u32,
    };

    pub const ValidatedFrame = union(enum) {
        data: struct {
            stream_id: u31,
            end_stream: bool,
            payload: []const u8,
        },
        headers: struct {
            stream_id: u31,
            end_stream: bool,
            end_headers: bool,
            header_block: []const u8,
        },
        rst_stream: struct {
            stream_id: u31,
            error_code: u32,
        },
        settings: struct {
            ack: bool,
            count: usize,
        },
        ping: struct {
            ack: bool,
            opaque_data: [8]u8,
        },
        goaway: struct {
            last_stream_id: u31,
            error_code: u32,
            debug_data: []const u8,
        },
        window_update: struct {
            stream_id: u31,
            increment: u31,
        },
        continuation: struct {
            stream_id: u31,
            end_headers: bool,
            header_block: []const u8,
        },
        unknown: struct {
            raw_type: u8,
            stream_id: u31,
            payload: []const u8,
        },
    };

    pub fn validateConnectionPreface(raw: []const u8) WireError!void {
        if (raw.len < connection_preface.len) return error.InvalidH2Preface;
        if (!std.mem.eql(u8, raw[0..connection_preface.len], connection_preface)) {
            return error.InvalidH2Preface;
        }
    }

    pub fn parseFrameHeader(raw: []const u8, max_frame_size: u24) WireError!FrameHeader {
        if (max_frame_size < min_max_frame_size) return error.FrameSizeError;
        if (raw.len < frame_header_bytes) return error.IncompleteFrameHeader;

        const length: u24 = (@as(u24, raw[0]) << 16) | (@as(u24, raw[1]) << 8) | @as(u24, raw[2]);
        if (length > max_frame_size) return error.FrameSizeError;

        const frame_type: FrameType = @fromBackingInt(@intCast(raw[3]));
        const flags = raw[4];
        const stream_raw: u32 = std.mem.readInt(u32, raw[5..9], .big);
        const stream_id: u31 = @truncate(stream_raw & 0x7fff_ffff);

        return .{
            .length = length,
            .frame_type = frame_type,
            .flags = flags,
            .stream_id = stream_id,
        };
    }

    /// Validates a complete HTTP/2 frame (header + payload) against RFC 9113 structural rules.
    pub fn validateFrame(header: FrameHeader, payload: []const u8, limits: Limits) WireError!ValidatedFrame {
        if (payload.len < header.length) return error.IncompleteFramePayload;
        const body = payload[0..header.length];

        switch (header.frame_type) {
            .data => {
                if (header.stream_id == 0) return error.ProtocolError;
                const unpadded = try stripPadding(body, (header.flags & flag_padded) != 0);
                return .{ .data = .{
                    .stream_id = header.stream_id,
                    .end_stream = (header.flags & flag_end_stream) != 0,
                    .payload = unpadded,
                } };
            },
            .headers => {
                if (header.stream_id == 0) return error.ProtocolError;
                var unpadded = try stripPadding(body, (header.flags & flag_padded) != 0);
                if ((header.flags & flag_priority) != 0) {
                    if (unpadded.len < 5) return error.FrameSizeError;
                    const dep_raw = std.mem.readInt(u32, unpadded[0..4], .big);
                    const dep_stream: u31 = @truncate(dep_raw & 0x7fff_ffff);
                    // RFC 9113 §5.3.1: A stream cannot depend on itself.
                    if (dep_stream == header.stream_id) return error.ProtocolError;
                    unpadded = unpadded[5..];
                }
                return .{ .headers = .{
                    .stream_id = header.stream_id,
                    .end_stream = (header.flags & flag_end_stream) != 0,
                    .end_headers = (header.flags & flag_end_headers) != 0,
                    .header_block = unpadded,
                } };
            },
            .rst_stream => {
                if (header.stream_id == 0) return error.ProtocolError;
                if (body.len != 4) return error.FrameSizeError;
                return .{ .rst_stream = .{
                    .stream_id = header.stream_id,
                    .error_code = std.mem.readInt(u32, body[0..4], .big),
                } };
            },
            .settings => {
                if (header.stream_id != 0) return error.ProtocolError;
                const is_ack = (header.flags & flag_ack) != 0;
                if (is_ack) {
                    if (body.len != 0) return error.FrameSizeError;
                    return .{ .settings = .{ .ack = true, .count = 0 } };
                }
                if (body.len % 6 != 0) return error.FrameSizeError;
                const count = body.len / 6;
                if (count > limits.max_settings_entries) return error.FrameSizeError;
                var i: usize = 0;
                while (i < count) : (i += 1) {
                    const off = i * 6;
                    const id = std.mem.readInt(u16, body[off..][0..2], .big);
                    const val = std.mem.readInt(u32, body[off + 2 ..][0..4], .big);
                    // Validate RFC 9113 §6.5.2 parameter bounds.
                    switch (id) {
                        0x2 => if (val > 1) return error.ProtocolError, // SETTINGS_ENABLE_PUSH
                        0x4 => if (val > 0x7fff_ffff) return error.ProtocolError, // SETTINGS_INITIAL_WINDOW_SIZE
                        0x5 => if (val < min_max_frame_size or val > max_max_frame_size) return error.ProtocolError, // SETTINGS_MAX_FRAME_SIZE
                        else => {},
                    }
                }
                return .{ .settings = .{ .ack = false, .count = count } };
            },
            .ping => {
                if (header.stream_id != 0) return error.ProtocolError;
                if (body.len != 8) return error.FrameSizeError;
                return .{ .ping = .{
                    .ack = (header.flags & flag_ack) != 0,
                    .opaque_data = body[0..8].*,
                } };
            },
            .goaway => {
                if (header.stream_id != 0) return error.ProtocolError;
                if (body.len < 8) return error.FrameSizeError;
                const last_raw = std.mem.readInt(u32, body[0..4], .big);
                const err_code = std.mem.readInt(u32, body[4..8], .big);
                return .{ .goaway = .{
                    .last_stream_id = @truncate(last_raw & 0x7fff_ffff),
                    .error_code = err_code,
                    .debug_data = body[8..],
                } };
            },
            .window_update => {
                if (body.len != 4) return error.FrameSizeError;
                const inc_raw = std.mem.readInt(u32, body[0..4], .big);
                const inc: u31 = @truncate(inc_raw & 0x7fff_ffff);
                if (inc == 0) return error.ProtocolError;
                return .{ .window_update = .{
                    .stream_id = header.stream_id,
                    .increment = inc,
                } };
            },
            .continuation => {
                if (header.stream_id == 0) return error.ProtocolError;
                return .{ .continuation = .{
                    .stream_id = header.stream_id,
                    .end_headers = (header.flags & flag_end_headers) != 0,
                    .header_block = body,
                } };
            },
            else => return .{ .unknown = .{
                .raw_type = @backingInt(header.frame_type),
                .stream_id = header.stream_id,
                .payload = body,
            } },
        }
    }

    fn stripPadding(body: []const u8, padded: bool) WireError![]const u8 {
        if (!padded) return body;
        if (body.len < 1) return error.ProtocolError;
        const pad_len: usize = body[0];
        if (pad_len >= body.len) return error.ProtocolError;
        return body[1 .. body.len - pad_len];
    }

    pub const DecodedHeaderList = struct {
        items: []OwnedHeader,
        total_list_bytes: usize,

        pub fn deinit(self: *DecodedHeaderList, allocator: std.mem.Allocator) void {
            for (self.items) |*h| h.deinit(allocator);
            if (self.items.len > 0) allocator.free(self.items);
            self.items = &.{};
        }
    };

    const StaticEntry = struct { name: []const u8, value: []const u8 };
    const hpack_static_table = [_]StaticEntry{
        .{ .name = ":authority", .value = "" },
        .{ .name = ":method", .value = "GET" },
        .{ .name = ":method", .value = "POST" },
        .{ .name = ":path", .value = "/" },
        .{ .name = ":path", .value = "/index.html" },
        .{ .name = ":scheme", .value = "http" },
        .{ .name = ":scheme", .value = "https" },
        .{ .name = ":status", .value = "200" },
        .{ .name = ":status", .value = "204" },
        .{ .name = ":status", .value = "206" },
        .{ .name = ":status", .value = "304" },
        .{ .name = ":status", .value = "400" },
        .{ .name = ":status", .value = "404" },
        .{ .name = ":status", .value = "500" },
        .{ .name = "accept-charset", .value = "" },
        .{ .name = "accept-encoding", .value = "gzip, deflate" },
        .{ .name = "accept-language", .value = "" },
        .{ .name = "accept-ranges", .value = "" },
        .{ .name = "accept", .value = "" },
        .{ .name = "access-control-allow-origin", .value = "" },
        .{ .name = "age", .value = "" },
        .{ .name = "allow", .value = "" },
        .{ .name = "authorization", .value = "" },
        .{ .name = "cache-control", .value = "" },
        .{ .name = "content-disposition", .value = "" },
        .{ .name = "content-encoding", .value = "" },
        .{ .name = "content-language", .value = "" },
        .{ .name = "content-length", .value = "" },
        .{ .name = "content-location", .value = "" },
        .{ .name = "content-range", .value = "" },
        .{ .name = "content-type", .value = "" },
        .{ .name = "cookie", .value = "" },
        .{ .name = "date", .value = "" },
        .{ .name = "etag", .value = "" },
        .{ .name = "expect", .value = "" },
        .{ .name = "expires", .value = "" },
        .{ .name = "from", .value = "" },
        .{ .name = "host", .value = "" },
        .{ .name = "if-match", .value = "" },
        .{ .name = "if-modified-since", .value = "" },
        .{ .name = "if-none-match", .value = "" },
        .{ .name = "if-range", .value = "" },
        .{ .name = "if-unmodified-since", .value = "" },
        .{ .name = "last-modified", .value = "" },
        .{ .name = "link", .value = "" },
        .{ .name = "location", .value = "" },
        .{ .name = "max-forwards", .value = "" },
        .{ .name = "proxy-authenticate", .value = "" },
        .{ .name = "proxy-authorization", .value = "" },
        .{ .name = "range", .value = "" },
        .{ .name = "referer", .value = "" },
        .{ .name = "refresh", .value = "" },
        .{ .name = "retry-after", .value = "" },
        .{ .name = "server", .value = "" },
        .{ .name = "set-cookie", .value = "" },
        .{ .name = "strict-transport-security", .value = "" },
        .{ .name = "transfer-encoding", .value = "" },
        .{ .name = "user-agent", .value = "" },
        .{ .name = "vary", .value = "" },
        .{ .name = "via", .value = "" },
        .{ .name = "www-authenticate", .value = "" },
    };

    /// Decodes a bounded HPACK header block (static table + non-Huffman literal representations)
    /// while strictly enforcing `SETTINGS_MAX_HEADER_LIST_SIZE`, header count caps, lowercase
    /// RFC 9113 header names, and pseudo-header ordering.
    pub fn decodeHpackHeaderBlockAlloc(
        allocator: std.mem.Allocator,
        block: []const u8,
        limits: Limits,
    ) WireError!DecodedHeaderList {
        var list: std.ArrayList(OwnedHeader) = .empty;
        errdefer {
            for (list.items) |*h| h.deinit(allocator);
            list.deinit(allocator);
        }

        var pos: usize = 0;
        var total_list_bytes: usize = 0;
        var saw_regular_header = false;

        while (pos < block.len) {
            const first = block[pos];
            var name_slice: []const u8 = undefined;
            var value_slice: []const u8 = undefined;

            if ((first & 0x80) != 0) {
                // Indexed Header Field (RFC 7541 §6.1)
                const idx = try decodeHpackInt(block, &pos, 7);
                if (idx == 0 or idx > hpack_static_table.len) return error.InvalidHpackEncoding;
                const entry = hpack_static_table[idx - 1];
                name_slice = entry.name;
                value_slice = entry.value;
            } else if ((first & 0x40) != 0) {
                // Literal Header Field with Incremental Indexing (6-bit prefix)
                const name_idx = try decodeHpackInt(block, &pos, 6);
                name_slice = try readHpackName(block, &pos, name_idx);
                value_slice = try readHpackString(block, &pos);
            } else if ((first & 0xe0) == 0x20) {
                // Dynamic Table Size Update (5-bit prefix) - validate integer and skip
                _ = try decodeHpackInt(block, &pos, 5);
                continue;
            } else {
                // Literal Header Field without / never indexing (4-bit prefix)
                const name_idx = try decodeHpackInt(block, &pos, 4);
                name_slice = try readHpackName(block, &pos, name_idx);
                value_slice = try readHpackString(block, &pos);
            }

            if (list.items.len >= limits.max_headers) return error.TooManyHeaders;

            try validateH2Header(name_slice, value_slice, &saw_regular_header);

            // RFC 9113 §6.5.2: header list size includes 32-byte overhead per entry.
            const entry_size = std.math.add(usize, name_slice.len + value_slice.len, 32) catch return error.HeaderListTooLarge;
            total_list_bytes = std.math.add(usize, total_list_bytes, entry_size) catch return error.HeaderListTooLarge;
            if (total_list_bytes > limits.max_header_list_bytes) return error.HeaderListTooLarge;

            const name_dup = try allocator.dupe(u8, name_slice);
            errdefer allocator.free(name_dup);
            const value_dup = try allocator.dupe(u8, value_slice);
            errdefer allocator.free(value_dup);

            try list.append(allocator, .{ .name = name_dup, .value = value_dup });
        }

        return .{
            .items = try list.toOwnedSlice(allocator),
            .total_list_bytes = total_list_bytes,
        };
    }

    fn validateH2Header(name: []const u8, value: []const u8, saw_regular: *bool) WireError!void {
        if (name.len == 0 or name.len > max_header_name_bytes) return error.InvalidHeaderName;
        if (value.len > max_header_value_bytes or !isValidHeaderValue(value)) return error.InvalidHeaderValue;

        if (name[0] == ':') {
            if (saw_regular.*) return error.InvalidPseudoHeader;
            const valid_pseudo = std.mem.eql(u8, name, ":method") or
                std.mem.eql(u8, name, ":scheme") or
                std.mem.eql(u8, name, ":authority") or
                std.mem.eql(u8, name, ":path") or
                std.mem.eql(u8, name, ":status");
            if (!valid_pseudo) return error.InvalidPseudoHeader;
            return;
        }

        saw_regular.* = true;
        for (name) |ch| {
            if (ch >= 'A' and ch <= 'Z') return error.UppercaseHeaderName;
        }
        if (!isValidToken(name)) return error.InvalidHeaderName;
        // RFC 9113 §8.2.2: connection-specific headers are forbidden in HTTP/2.
        if (std.mem.eql(u8, name, "connection") or
            std.mem.eql(u8, name, "keep-alive") or
            std.mem.eql(u8, name, "transfer-encoding") or
            std.mem.eql(u8, name, "upgrade"))
        {
            return error.ProtocolError;
        }
    }

    fn readHpackName(block: []const u8, pos: *usize, name_idx: usize) WireError![]const u8 {
        if (name_idx == 0) return readHpackString(block, pos);
        if (name_idx > hpack_static_table.len) return error.InvalidHpackEncoding;
        return hpack_static_table[name_idx - 1].name;
    }

    fn readHpackString(block: []const u8, pos: *usize) WireError![]const u8 {
        if (pos.* >= block.len) return error.InvalidHpackEncoding;
        const is_huffman = (block[pos.*] & 0x80) != 0;
        if (is_huffman) return error.InvalidHpackEncoding;
        const len = try decodeHpackInt(block, pos, 7);
        if (len > block.len - pos.*) return error.InvalidHpackEncoding;
        const out = block[pos.* .. pos.* + len];
        pos.* += len;
        return out;
    }

    fn decodeHpackInt(block: []const u8, pos: *usize, comptime prefix_bits: u4) WireError!usize {
        if (pos.* >= block.len) return error.InvalidHpackEncoding;
        const mask: u8 = (@as(u8, 1) << prefix_bits) - 1;
        var val: usize = block[pos.*] & mask;
        pos.* += 1;
        if (val < mask) return val;

        var shift: u6 = 0;
        while (pos.* < block.len) {
            const b = block[pos.*];
            pos.* += 1;
            if (shift >= @bitSizeOf(usize)) return error.InvalidHpackEncoding;
            const part = std.math.shlExact(usize, @as(usize, b & 0x7f), shift) catch return error.InvalidHpackEncoding;
            val = std.math.add(usize, val, part) catch return error.InvalidHpackEncoding;
            if ((b & 0x80) == 0) return val;
            shift += 7;
        }
        return error.InvalidHpackEncoding;
    }
};

test "http1 parseResponseHead accepts valid response and rejects smuggling and floods" {
    var hdrs: [16]HeaderView = undefined;
    const ok_raw = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 5\r\n\r\nhello";
    const parsed = try http1.parseResponseHead(ok_raw, &hdrs, .{});
    try std.testing.expectEqual(@as(u16, 200), parsed.status);
    try std.testing.expectEqual(@as(usize, 2), parsed.headers.len);
    try std.testing.expectEqual(@as(?usize, 5), parsed.content_length);

    // Reject TE + CL smuggling
    const smuggle = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n";
    try std.testing.expectError(error.ConflictingFraming, http1.parseResponseHead(smuggle, &hdrs, .{}));

    // Reject obs-fold
    const obs = "HTTP/1.1 200 OK\r\nX-Test: a\r\n b\r\n\r\n";
    try std.testing.expectError(error.ObsFoldRejected, http1.parseResponseHead(obs, &hdrs, .{}));

    // Reject whitespace before colon
    const ws_name = "HTTP/1.1 200 OK\r\nContent-Length : 5\r\n\r\n";
    try std.testing.expectError(error.InvalidHeaderName, http1.parseResponseHead(ws_name, &hdrs, .{}));

    // Reject header count flood
    try std.testing.expectError(
        error.TooManyHeaders,
        http1.parseResponseHead(ok_raw, &hdrs, .{ .max_headers = 1 }),
    );
}

test "http2 frame validation and bounded HPACK decoding enforce RFC 9113 bounds" {
    try http2.validateConnectionPreface(http2.connection_preface);
    try std.testing.expectError(error.InvalidH2Preface, http2.validateConnectionPreface("GET / HTTP/1.1\r\n\r\n"));

    // Valid SETTINGS frame (MAX_FRAME_SIZE = 32768)
    const settings_frame = [_]u8{
        0x00, 0x00, 0x06, // length = 6
        0x04, // SETTINGS
        0x00, // flags
        0x00, 0x00, 0x00, 0x00, // stream 0
        0x00, 0x05, 0x00, 0x00, 0x80, 0x00, // id=5, val=32768
    };
    const fh = try http2.parseFrameHeader(&settings_frame, http2.min_max_frame_size);
    const vf = try http2.validateFrame(fh, settings_frame[9..], .{});
    try std.testing.expectEqual(@as(usize, 1), vf.settings.count);

    // Invalid WINDOW_UPDATE increment = 0
    const bad_wu = [_]u8{ 0, 0, 4, 0x08, 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    const wuh = try http2.parseFrameHeader(&bad_wu, http2.min_max_frame_size);
    try std.testing.expectError(error.ProtocolError, http2.validateFrame(wuh, bad_wu[9..], .{}));

    // HPACK: :status 200 (index 8 -> 0x88), literal content-type (name idx 31 -> 0x0f 0x10) = "text/plain"
    const hpack_block = [_]u8{
        0x88, // indexed :status 200
        0x0f, 0x10, // literal without indexing, name idx 31 (content-type)
        0x0a, 't',
        'e',  'x',
        't',  '/',
        'p',  'l',
        'a',  'i',
        'n',
    };
    var decoded = try http2.decodeHpackHeaderBlockAlloc(std.testing.allocator, &hpack_block, .{});
    defer decoded.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), decoded.items.len);
    try std.testing.expectEqualStrings(":status", decoded.items[0].name);
    try std.testing.expectEqualStrings("200", decoded.items[0].value);
    try std.testing.expectEqualStrings("content-type", decoded.items[1].name);
    try std.testing.expectEqualStrings("text/plain", decoded.items[1].value);

    // HPACK header list size cap
    try std.testing.expectError(
        error.HeaderListTooLarge,
        http2.decodeHpackHeaderBlockAlloc(std.testing.allocator, &hpack_block, .{ .max_header_list_bytes = 40 }),
    );
}
