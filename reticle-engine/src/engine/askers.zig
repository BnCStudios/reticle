//! What a document has of the one that sent its frame there, where its address says nothing of a server:
//! HTML, "initiator policy container". The document that asked can be gone before the new one is there.

const std = @import("std");
const storage_mod = @import("storage");
const Sandbox = @import("../bridge/sandbox.zig").Sandbox;
const EngineState = @import("state.zig").EngineState;

const CspList = storage_mod.policy.CspList;

pub const Asker = struct {
    /// `EngineState.address`
    address: []u8,
    sandbox: Sandbox,
    csp: ?CspList = null,

    pub fn of(st: *const EngineState) !Asker {
        const allocator = st.allocator;
        const address = try allocator.dupe(u8, st.address());
        errdefer allocator.free(address);
        var csp: ?CspList = null;
        errdefer if (csp) |*list| list.deinit();
        if (st.csp) |*own| {
            csp = .init(allocator);
            try csp.?.inherit(own);
            const self_origin = if (own.self_origin) |*origin| origin else &st.current_origin;
            csp.?.self_origin = try self_origin.clone(allocator);
        }
        return .{ .address = address, .sandbox = st.bridge.sandbox, .csp = csp };
    }

    pub fn deinit(self: *Asker, allocator: std.mem.Allocator) void {
        allocator.free(self.address);
        if (self.csp) |*list| list.deinit();
        self.* = undefined;
    }
};
