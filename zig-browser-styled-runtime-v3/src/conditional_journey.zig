//! A bounded, verified resource roster owned by the immediately committed
//! static loopback document. Ordinary navigation and pinned profiles do not
//! use it. History entries still own their separate frame/action snapshots.
const std = @import("std");
const transport = @import("transport");
const wire = transport.conditional_response;
const SlotLimit = 16;
const ByteLimit = 256 * 1024;
const Seen = struct { kind: transport.ConditionalKind, path: []const u8 };

const Entry = struct {
    port: u16,
    kind: transport.ConditionalKind,
    path: []const u8,
    tag: wire.Tag,
    body: []const u8,
    hash: [32]u8,

    fn digest(bytes: []const u8) [32]u8 {
        var d: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &d, .{});
        return d;
    }
};
const Set = struct {
    memory: std.heap.ArenaAllocator,
    owner: []const u8,
    port: u16,
    slot: [SlotLimit]Entry = undefined,
    len: usize = 0,
    bytes: usize = 0,
    seen: [SlotLimit]Seen = undefined,
    seen_count: usize = 0,

    fn init(gpa: std.mem.Allocator, port: u16, owner: []const u8) !Set {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const held = try arena.allocator().dupe(u8, owner);
        return .{ .memory = arena, .owner = held, .port = port };
    }

    fn find(self: *const Set, kind: transport.ConditionalKind, path: []const u8) ?*const Entry {
        for (self.slot[0..self.len]) |*r| {
            if (r.port == self.port and r.kind == kind and std.mem.eql(u8, r.path, path)) return r;
        }
        return null;
    }

    // One accepted representation for a canonical resource within this
    // closed render. Do not retain stale material if a duplicate route
    // could respond differently later in the same transaction.
    fn enroll(self: *Set, kind: transport.ConditionalKind, path: []const u8) !void {
        if (self.seen_count == SlotLimit) return error.ConditionalResourceLimit;
        for (self.seen[0..self.seen_count]) |seen| {
            if (seen.kind == kind and std.mem.eql(u8, seen.path, path)) return error.DuplicateConditionalResource;
        }
        const held = try self.memory.allocator().dupe(u8, path);
        self.seen[self.seen_count] = .{ .kind = kind, .path = held };
        self.seen_count += 1;
    }

    fn keep(self: *Set, kind: transport.ConditionalKind, path: []const u8, tag: wire.Tag, body: []const u8) !void {
        if (self.find(kind, path) != null or self.len == SlotLimit or body.len > ByteLimit - self.bytes) return;
        const a = self.memory.allocator();
        if (self.seen_count == 0) return error.UnfinishedConditionalJourney;
        const latest = self.seen[self.seen_count - 1];
        if (latest.kind != kind or !std.mem.eql(u8, latest.path, path)) return error.UnfinishedConditionalJourney;
        const name = latest.path;
        const bytes = try a.dupe(u8, body);
        self.slot[self.len] = .{ .port = self.port, .kind = kind, .path = name, .tag = tag, .body = bytes, .hash = Entry.digest(bytes) };
        self.len += 1;
        self.bytes += bytes.len;
    }
};

pub const Store = struct {
    retained: ?Set = null,
    candidate: ?Set = null,

    pub fn deferDiscard(self: *Store) void {
        if (self.candidate) |*q| q.memory.deinit();
        self.candidate = null;
    }

    pub fn deinit(self: *Store) void {
        self.deferDiscard();
        if (self.retained) |*q| q.memory.deinit();
        self.retained = null;
    }

    pub fn open(self: *Store, gpa: std.mem.Allocator, port: u16, path: []const u8) !void {
        if (self.candidate != null) return error.UnfinishedConditionalJourney;
        self.candidate = try Set.init(gpa, port, path);
    }

    /// Only the already successful Session commit may move ownership.
    /// Any parser, style, viewport or frame failure drops staged bytes.
    pub fn publish(self: *Store) void {
        if (self.candidate) |q| {
            if (self.retained) |*old| old.memory.deinit();
            self.retained = q;
            self.candidate = null;
        }
    }

    pub noinline fn get(self: *Store, io: std.Io, kind: transport.ConditionalKind, path: []const u8, scratch: []u8) ![]const u8 {
        const dest = if (self.candidate) |*q| q else return error.UnfinishedConditionalJourney;
        try dest.enroll(kind, path);
        const old = if (self.retained) |*q| ex: {
            if (q.port != dest.port or !std.mem.eql(u8, q.owner, dest.owner)) break :ex null;
            const exact = q.find(kind, path) orelse break :ex null;
            if (exact.body.len > scratch.len) break :ex null;
            if (!std.mem.eql(u8, &exact.hash, &Entry.digest(exact.body))) return error.StaleConditionalRepresentation;
            break :ex exact;
        } else null;
        const prior: ?wire.Prior = if (old) |r| .{ .validator = r.tag, .bytes = r.body.len } else null;
        const delivered = try transport.fetchConditionalLocal(io, dest.port, path, kind, prior, scratch);
        switch (delivered.result) {
            .fetched => |tag| {
                if (tag) |validator| try dest.keep(kind, path, validator, delivered.body);
                return delivered.body;
            },
            .not_modified => |retain| {
                const found = old orelse return error.UnexpectedNotModified;
                // Return a fresh caller-owned view, not a borrow from the
                // former entry's arena that may die at publication.
                const placement = scratch[0..found.body.len];
                @memcpy(placement, found.body);
                if (retain) try dest.keep(kind, path, found.tag, placement);
                return placement;
            },
        }
    }
};
