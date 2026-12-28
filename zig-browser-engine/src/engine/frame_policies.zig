//! Whether a document that came for a frame lets the documents around show it: `frame-ancestors` of its
//! policy or, without that, `X-Frame-Options`.

const std = @import("std");
const storage_mod = @import("storage");
const Bridge = @import("../bridge.zig").Bridge;
const loads_mod = @import("loads.zig");

const Origin = storage_mod.Origin;

/// `parent` has the frame, and `origin` is that of the address the document came from.
pub fn allows(parent: *const Bridge, response: *const loads_mod.Response, policy: ?*const storage_mod.policy.CspList, origin: *const Origin) !bool {
    if (policy) |list| if (list.hasAncestors()) return isEachNamed(parent, list, origin);
    return switch (optionsOf(response)) {
        .none => true,
        .deny => false,
        .same_origin => {
            var around: ?*const Bridge = parent;
            while (around) |window| : (around = window.parent) if (!origin.isSameOrigin(window.current_origin)) return false;
            return true;
        },
    };
}

fn isEachNamed(parent: *const Bridge, list: *const storage_mod.policy.CspList, origin: *const Origin) !bool {
    var around: ?*const Bridge = parent;
    while (around) |window| : (around = window.parent) {
        // Without an origin it is none that a policy can name, and "null" is no address.
        const address = try window.current_origin.serialize(parent.allocator);
        defer parent.allocator.free(address);
        if (!list.allows(.frame_ancestors, origin, address, null)) return false;
    }
    return true;
}

const Options = enum { none, deny, same_origin };

/// HTML, "check a navigation response's adherence to X-Frame-Options": several values that differ and of
/// which one is known allow nothing.
fn optionsOf(response: *const loads_mod.Response) Options {
    var first: ?[]const u8 = null;
    var has_known = false;
    var differ = false;
    for (response.headers) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "x-frame-options")) continue;
        var values = std.mem.splitScalar(u8, header.value, ',');
        while (values.next()) |raw| {
            const value = std.mem.trim(u8, raw, " \t");
            for ([_][]const u8{ "deny", "allowall", "sameorigin" }) |known| {
                if (std.ascii.eqlIgnoreCase(value, known)) has_known = true;
            }
            if (first) |one| {
                if (!std.ascii.eqlIgnoreCase(one, value)) differ = true;
            } else first = value;
        }
    }
    const value = first orelse return .none;
    if (differ) return if (has_known) .deny else .none;
    if (std.ascii.eqlIgnoreCase(value, "deny")) return .deny;
    return if (std.ascii.eqlIgnoreCase(value, "sameorigin")) .same_origin else .none;
}
