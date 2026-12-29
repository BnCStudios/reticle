//! What requests share: the trusted roots, read once, and open connections.

const std = @import("std");
const sluice = @import("sluice");

/// Keep at one address while requests use it, and use one `Io` for all of them.
/// Requests on several threads may share one.
pub const Network = struct {
    /// Must be thread-safe when requests run at the same time.
    gpa: std.mem.Allocator,
    connections: sluice.IdleConnections,
    lock: std.Io.Mutex = .init,
    roots: ?sluice.FetchRoots = null,

    /// Trusts the roots of the system. They are read for the first `https` request.
    pub fn init(gpa: std.mem.Allocator) Network {
        return .{ .gpa = gpa, .connections = .{ .gpa = gpa } };
    }

    /// Trusts only what is in `bundle`, for example a private CA. Owns `bundle`,
    /// which was allocated with `gpa`, unless this fails.
    pub fn trusting(gpa: std.mem.Allocator, bundle: std.crypto.Certificate.Bundle) error{EmptyTrustStore}!Network {
        var network: Network = .init(gpa);
        network.roots = try .only(gpa, bundle);
        return network;
    }

    /// No request may use it any more.
    pub fn deinit(self: *Network, io: std.Io) void {
        self.connections.deinit(io);
        if (self.roots) |*roots| roots.deinit();
        self.* = undefined;
    }

    /// The roots, at an address that stays. A failure is not kept, so the next request tries again.
    pub fn trustedRoots(self: *Network, io: std.Io) !*sluice.FetchRoots {
        try self.lock.lock(io);
        defer self.lock.unlock(io);
        if (self.roots == null) self.roots = try .system(self.gpa, io);
        return &self.roots.?;
    }
};
