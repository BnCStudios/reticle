const std = @import("std");
const cookie_mod = @import("cookie.zig");
const storage_mod = @import("storage.zig");

pub const snapshot_magic = [4]u8{ 'Z', 'B', 'S', '2' };
pub const snapshot_version: u16 = 1;
pub const header_size: usize = 12; // 4 magic + 2 version + 2 flags + 4 crc32
pub const max_snapshot_bytes: usize = 16 * 1024 * 1024;
pub const max_permissions: usize = 1_024;

pub const SnapshotError = error{
    SnapshotTooLarge,
    TruncatedSnapshot,
    InvalidMagic,
    UnsupportedVersion,
    ChecksumMismatch,
    TrailingBytes,
    CorruptSnapshot,
    LimitExceeded,
    OutOfMemory,
};

pub const PermissionState = enum(u8) {
    prompt = 0,
    granted = 1,
    denied = 2,
};

pub const PermissionEntry = struct {
    origin_key: []u8,
    permission: []u8,
    state: PermissionState,

    pub fn deinit(self: *PermissionEntry, allocator: std.mem.Allocator) void {
        allocator.free(self.origin_key);
        allocator.free(self.permission);
    }
};

pub const ProfileSnapshot = struct {
    allocator: std.mem.Allocator,
    cookies: cookie_mod.CookieJar,
    storage: storage_mod.StorageManager,
    permissions: std.ArrayList(PermissionEntry) = .empty,

    pub fn init(
        allocator: std.mem.Allocator,
        cookie_limits: cookie_mod.CookieLimits,
        storage_limits: storage_mod.StorageLimits,
    ) ProfileSnapshot {
        return .{
            .allocator = allocator,
            .cookies = cookie_mod.CookieJar.init(allocator, cookie_limits),
            .storage = storage_mod.StorageManager.init(allocator, storage_limits),
        };
    }

    pub fn deinit(self: *ProfileSnapshot) void {
        self.cookies.deinit();
        self.storage.deinit();
        for (self.permissions.items) |*p| p.deinit(self.allocator);
        self.permissions.deinit(self.allocator);
    }

    pub fn setPermission(
        self: *ProfileSnapshot,
        origin_key: []const u8,
        permission: []const u8,
        state: PermissionState,
    ) !void {
        for (self.permissions.items) |*p| {
            if (std.mem.eql(u8, p.origin_key, origin_key) and std.mem.eql(u8, p.permission, permission)) {
                p.state = state;
                return;
            }
        }
        if (self.permissions.items.len >= max_permissions) return error.LimitExceeded;
        const ok = try self.allocator.dupe(u8, origin_key);
        errdefer self.allocator.free(ok);
        const perm = try self.allocator.dupe(u8, permission);
        errdefer self.allocator.free(perm);
        try self.permissions.append(self.allocator, .{
            .origin_key = ok,
            .permission = perm,
            .state = state,
        });
    }

    pub fn getPermission(self: *const ProfileSnapshot, origin_key: []const u8, permission: []const u8) PermissionState {
        for (self.permissions.items) |p| {
            if (std.mem.eql(u8, p.origin_key, origin_key) and std.mem.eql(u8, p.permission, permission)) {
                return p.state;
            }
        }
        return .prompt;
    }

    /// Deterministically serializes persistent cookies, localStorage, and permissions into a
    /// versioned, CRC32-protected binary snapshot.
    pub fn serialize(self: *const ProfileSnapshot, allocator: std.mem.Allocator) SnapshotError![]u8 {
        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(allocator);

        // 1. Persistent cookies (sorted deterministically by domain, path, name)
        var cookie_indices: std.ArrayList(usize) = .empty;
        defer cookie_indices.deinit(allocator);
        for (self.cookies.cookies.items, 0..) |c, idx| {
            if (c.expires_epoch_s != null) {
                try cookie_indices.append(allocator, idx);
            }
        }
        const CookieSort = struct {
            items: []const cookie_mod.Cookie,
            pub fn lessThan(ctx: @This(), a_i: usize, b_i: usize) bool {
                const a = ctx.items[a_i];
                const b = ctx.items[b_i];
                const dc = std.mem.order(u8, a.domain, b.domain);
                if (dc != .eq) return dc == .lt;
                const pc = std.mem.order(u8, a.path, b.path);
                if (pc != .eq) return pc == .lt;
                return std.mem.order(u8, a.name, b.name) == .lt;
            }
        };
        std.mem.sort(usize, cookie_indices.items, CookieSort{ .items = self.cookies.cookies.items }, CookieSort.lessThan);

        try writeU32(&payload, allocator, @intCast(cookie_indices.items.len));
        for (cookie_indices.items) |idx| {
            const c = self.cookies.cookies.items[idx];
            try writeSlice(&payload, allocator, c.name);
            try writeSlice(&payload, allocator, c.value);
            try writeSlice(&payload, allocator, c.domain);
            try writeSlice(&payload, allocator, c.path);
            const flags: u8 = (@as(u8, @intFromBool(c.host_only)) << 0) |
                (@as(u8, @intFromBool(c.secure)) << 1) |
                (@as(u8, @intFromBool(c.http_only)) << 2);
            try payload.append(allocator, flags);
            try payload.append(allocator, @backingInt(c.same_site));
            try writeI64(&payload, allocator, c.expires_epoch_s.?);
        }

        // 2. localStorage buckets (sorted deterministically by origin_key and item key)
        var bucket_indices: std.ArrayList(usize) = .empty;
        defer bucket_indices.deinit(allocator);
        for (self.storage.local_buckets.items, 0..) |b, idx| {
            if (b.entries.items.len > 0) try bucket_indices.append(allocator, idx);
        }
        const BucketSort = struct {
            items: []const storage_mod.OriginBucket,
            pub fn lessThan(ctx: @This(), a_i: usize, b_i: usize) bool {
                return std.mem.order(u8, ctx.items[a_i].origin_key, ctx.items[b_i].origin_key) == .lt;
            }
        };
        std.mem.sort(usize, bucket_indices.items, BucketSort{ .items = self.storage.local_buckets.items }, BucketSort.lessThan);

        try writeU32(&payload, allocator, @intCast(bucket_indices.items.len));
        for (bucket_indices.items) |bidx| {
            const bucket = &self.storage.local_buckets.items[bidx];
            try writeSlice(&payload, allocator, bucket.origin_key);

            var entry_indices: std.ArrayList(usize) = .empty;
            defer entry_indices.deinit(allocator);
            for (0..bucket.entries.items.len) |ei| try entry_indices.append(allocator, ei);
            const EntrySort = struct {
                items: []const storage_mod.StorageEntry,
                pub fn lessThan(ctx: @This(), a_i: usize, b_i: usize) bool {
                    return std.mem.order(u8, ctx.items[a_i].key, ctx.items[b_i].key) == .lt;
                }
            };
            std.mem.sort(usize, entry_indices.items, EntrySort{ .items = bucket.entries.items }, EntrySort.lessThan);

            try writeU32(&payload, allocator, @intCast(entry_indices.items.len));
            for (entry_indices.items) |ei| {
                const e = bucket.entries.items[ei];
                try writeSlice(&payload, allocator, e.key);
                try writeSlice(&payload, allocator, e.value);
            }
        }

        // 3. Permissions (sorted deterministically by origin_key, permission)
        var perm_indices: std.ArrayList(usize) = .empty;
        defer perm_indices.deinit(allocator);
        for (0..self.permissions.items.len) |pi| try perm_indices.append(allocator, pi);
        const PermSort = struct {
            items: []const PermissionEntry,
            pub fn lessThan(ctx: @This(), a_i: usize, b_i: usize) bool {
                const a = ctx.items[a_i];
                const b = ctx.items[b_i];
                const oc = std.mem.order(u8, a.origin_key, b.origin_key);
                if (oc != .eq) return oc == .lt;
                return std.mem.order(u8, a.permission, b.permission) == .lt;
            }
        };
        std.mem.sort(usize, perm_indices.items, PermSort{ .items = self.permissions.items }, PermSort.lessThan);

        try writeU32(&payload, allocator, @intCast(perm_indices.items.len));
        for (perm_indices.items) |pi| {
            const p = self.permissions.items[pi];
            try writeSlice(&payload, allocator, p.origin_key);
            try writeSlice(&payload, allocator, p.permission);
            try payload.append(allocator, @backingInt(p.state));
        }

        const total_len = header_size + payload.items.len;
        if (total_len > max_snapshot_bytes) return error.SnapshotTooLarge;

        const out = try allocator.alloc(u8, total_len);
        @memcpy(out[0..4], &snapshot_magic);
        std.mem.writeInt(u16, out[4..6], snapshot_version, .little);
        std.mem.writeInt(u16, out[6..8], 0, .little);
        const crc = std.hash.Crc32.hash(payload.items);
        std.mem.writeInt(u32, out[8..12], crc, .little);
        @memcpy(out[12..], payload.items);
        return out;
    }

    /// Fail-closed binary deserializer verifying magic, version, CRC32, bounds, and exact byte consumption.
    pub fn deserialize(
        allocator: std.mem.Allocator,
        bytes: []const u8,
        cookie_limits: cookie_mod.CookieLimits,
        storage_limits: storage_mod.StorageLimits,
    ) SnapshotError!ProfileSnapshot {
        if (bytes.len > max_snapshot_bytes) return error.SnapshotTooLarge;
        if (bytes.len < header_size) return error.TruncatedSnapshot;
        if (!std.mem.eql(u8, bytes[0..4], &snapshot_magic)) return error.InvalidMagic;

        const version = std.mem.readInt(u16, bytes[4..6], .little);
        if (version != snapshot_version) return error.UnsupportedVersion;
        const flags = std.mem.readInt(u16, bytes[6..8], .little);
        if (flags != 0) return error.CorruptSnapshot;

        const expected_crc = std.mem.readInt(u32, bytes[8..12], .little);
        const payload = bytes[12..];
        const actual_crc = std.hash.Crc32.hash(payload);
        if (actual_crc != expected_crc) return error.ChecksumMismatch;

        var profile = ProfileSnapshot.init(allocator, cookie_limits, storage_limits);
        errdefer profile.deinit();

        var cur = Reader{ .buf = payload };

        // 1. Cookies
        const cookie_count = try cur.readU32();
        if (cookie_count > cookie_limits.max_cookies_global) return error.LimitExceeded;
        for (0..cookie_count) |_| {
            const name_s = try cur.readSlice(cookie_limits.max_cookie_bytes);
            const val_s = try cur.readSlice(cookie_limits.max_cookie_bytes);
            const dom_s = try cur.readSlice(255);
            const path_s = try cur.readSlice(4096);
            if (name_s.len == 0 or dom_s.len == 0 or path_s.len == 0) return error.CorruptSnapshot;
            const cflags = try cur.readU8();
            if ((cflags & ~@as(u8, 0x07)) != 0) return error.CorruptSnapshot;
            const ss_raw = try cur.readU8();
            const same_site: cookie_mod.SameSite = switch (ss_raw) {
                0 => .strict,
                1 => .lax,
                2 => .none,
                else => return error.CorruptSnapshot,
            };
            const expires = try cur.readI64();

            const n_dup = try allocator.dupe(u8, name_s);
            errdefer allocator.free(n_dup);
            const v_dup = try allocator.dupe(u8, val_s);
            errdefer allocator.free(v_dup);
            const d_dup = try allocator.dupe(u8, dom_s);
            errdefer allocator.free(d_dup);
            const p_dup = try allocator.dupe(u8, path_s);
            errdefer allocator.free(p_dup);

            const seq = profile.cookies.next_seq;
            profile.cookies.next_seq += 1;
            try profile.cookies.cookies.append(allocator, .{
                .name = n_dup,
                .value = v_dup,
                .domain = d_dup,
                .path = p_dup,
                .host_only = (cflags & 0x01) != 0,
                .secure = (cflags & 0x02) != 0,
                .http_only = (cflags & 0x04) != 0,
                .same_site = same_site,
                .expires_epoch_s = expires,
                .creation_seq = seq,
                .last_access_seq = seq,
            });
        }

        // 2. localStorage buckets
        const bucket_count = try cur.readU32();
        if (bucket_count > storage_limits.max_origins) return error.LimitExceeded;
        for (0..bucket_count) |_| {
            const origin_key = try cur.readSlice(512);
            if (origin_key.len == 0) return error.CorruptSnapshot;
            const entry_count = try cur.readU32();
            if (entry_count > storage_limits.max_keys_per_origin) return error.LimitExceeded;
            for (0..entry_count) |_| {
                const k = try cur.readSlice(storage_limits.max_bytes_per_origin);
                const v = try cur.readSlice(storage_limits.max_bytes_per_origin);
                profile.storage.setItemByOriginKey(.local, origin_key, k, v, false) catch |err| switch (err) {
                    error.QuotaExceededError => return error.LimitExceeded,
                    error.SecurityError => return error.CorruptSnapshot,
                    error.OutOfMemory => return error.OutOfMemory,
                };
            }
        }

        // 3. Permissions
        const perm_count = try cur.readU32();
        if (perm_count > max_permissions) return error.LimitExceeded;
        for (0..perm_count) |_| {
            const ok = try cur.readSlice(512);
            const perm = try cur.readSlice(128);
            if (ok.len == 0 or perm.len == 0) return error.CorruptSnapshot;
            const st_raw = try cur.readU8();
            const st: PermissionState = switch (st_raw) {
                0 => .prompt,
                1 => .granted,
                2 => .denied,
                else => return error.CorruptSnapshot,
            };
            profile.setPermission(ok, perm, st) catch |err| switch (err) {
                error.LimitExceeded => return error.LimitExceeded,
                error.OutOfMemory => return error.OutOfMemory,
            };
        }

        if (cur.pos != cur.buf.len) return error.TrailingBytes;
        return profile;
    }
};

fn writeU32(list: *std.ArrayList(u8), allocator: std.mem.Allocator, v: u32) !void {
    var tmp: [4]u8 = undefined;
    std.mem.writeInt(u32, &tmp, v, .little);
    try list.appendSlice(allocator, &tmp);
}

fn writeI64(list: *std.ArrayList(u8), allocator: std.mem.Allocator, v: i64) !void {
    var tmp: [8]u8 = undefined;
    std.mem.writeInt(i64, &tmp, v, .little);
    try list.appendSlice(allocator, &tmp);
}

fn writeSlice(list: *std.ArrayList(u8), allocator: std.mem.Allocator, s: []const u8) !void {
    try writeU32(list, allocator, @intCast(s.len));
    try list.appendSlice(allocator, s);
}

const Reader = struct {
    buf: []const u8,
    pos: usize = 0,

    fn readU8(self: *Reader) SnapshotError!u8 {
        if (self.pos + 1 > self.buf.len) return error.TruncatedSnapshot;
        const v = self.buf[self.pos];
        self.pos += 1;
        return v;
    }

    fn readU32(self: *Reader) SnapshotError!u32 {
        if (self.pos + 4 > self.buf.len) return error.TruncatedSnapshot;
        const v = std.mem.readInt(u32, self.buf[self.pos..][0..4], .little);
        self.pos += 4;
        return v;
    }

    fn readI64(self: *Reader) SnapshotError!i64 {
        if (self.pos + 8 > self.buf.len) return error.TruncatedSnapshot;
        const v = std.mem.readInt(i64, self.buf[self.pos..][0..8], .little);
        self.pos += 8;
        return v;
    }

    fn readSlice(self: *Reader, max_len: usize) SnapshotError![]const u8 {
        const len = try self.readU32();
        if (len > max_len) return error.LimitExceeded;
        if (len > self.buf.len - self.pos) return error.TruncatedSnapshot;
        const s = self.buf[self.pos .. self.pos + len];
        self.pos += len;
        return s;
    }
};
