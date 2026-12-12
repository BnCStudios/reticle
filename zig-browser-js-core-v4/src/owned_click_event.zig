//! A single currently dispatching owned DOM event. Handles from prior
//! activations cannot read or alter this turn.
const route = @import("owned_event_route.zig");

pub const Phase = enum(u2) { capturing = 1, at_target = 2, bubbling = 3 };

pub const Turn = struct {
    serial: u32,
    target: route.Target,
    current: route.Target,
    phase: Phase = .at_target,
    canceled: bool = false,

    pub fn owns(self: Turn, serial: u32) bool {
        return self.serial == serial;
    }
};
