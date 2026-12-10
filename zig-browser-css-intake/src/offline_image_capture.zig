//! Closed resource report for a single scripts-off archived paint pass.
//! Route enrollment never comes from the page. Only the trusted host can
//! provide the exact-source digest and a finite loopback status observer.
const std = @import("std");
const bg = @import("cascade").StaticBackground;
const Sha = std.crypto.hash.sha2.Sha256;

pub const rootResourcePath = bg.rootResourcePath;
pub const Status = bg.MissingStatus;
pub const Route = struct { path: []const u8, status: ?Status = null };
pub const max_routes = 32;
pub const Witness = struct {
    ctx: *anyopaque,
    observe: *const fn (*anyopaque, []const u8) anyerror!Status,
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
    verified: bool = false,

    pub fn prepare(self: *Capture, actual: [32]u8) !void {
        self.verified = false;
        for (self.routes) |*row| row.status = null;
        if (!std.mem.eql(u8, &self.expected, &actual) or
            self.routes.len == 0 or self.routes.len > max_routes)
            return error.UnprovedBackgroundCaptureSource;
        var statuses: [max_routes]Status = undefined;
        for (self.routes, 0..) |row, i| {
            if (!bg.rootResourcePath(row.path)) return error.UnprovedBackgroundImageRoute;
            for (self.routes[0..i]) |previous| if (std.mem.eql(u8, previous.path, row.path))
                return error.UnprovedBackgroundImageRoute;
        }
        for (self.routes, 0..) |row, i| statuses[i] = try self.witness.observe(self.witness.ctx, row.path);
        for (self.routes, statuses[0..self.routes.len]) |*row, status| row.status = status;
        self.verified = true;
    }

    fn read(raw: *const anyopaque, path: []const u8) ?Status {
        const self: *const Capture = @ptrCast(@alignCast(raw));
        if (!self.verified) return null;
        for (self.routes) |row| if (std.mem.eql(u8, path, row.path)) return row.status;
        return null;
    }

    pub fn receiptDigest(self: *const Capture) [32]u8 {
        std.debug.assert(self.verified);
        var digest: Transcript = .{ .digest = Sha.init(.{}) };
        digest.append("offline-css-image-outcome/v1");
        digest.append(&self.expected);
        for (self.routes) |row| {
            digest.append(row.path);
            digest.append(&.{@intFromEnum(row.status.?)});
        }
        return digest.finish();
    }

    pub fn query(self: *const Capture) bg.OfflineImages {
        return .{ .ctx = self, .read = read };
    }
};
