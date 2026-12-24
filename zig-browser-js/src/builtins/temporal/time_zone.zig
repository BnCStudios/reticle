//! Time zones as Temporal gets them. Those with names other than UTC are not
//! there yet.

const std = @import("std");
const iso_text = @import("../../dates/iso_text.zig");
const units = @import("../../dates/units.zig");
const value = @import("../../value.zig");
const vm_mod = @import("../../vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// The offset from UTC in minutes of the time zone that `val` names.
pub fn offsetOf(vm: *Vm, val: Value) Error!i16 {
    if (val != .string) return vm.throwJsError("TypeError", "A time zone must be a string");
    const text = val.string.bytes;
    try vm.chargeText(text.len);
    if (offsetOfName(text)) |minutes| return minutes;
    if (iso_text.parseDateTime(text)) |parsed| {
        if (parsed.zone_name) |name| {
            if (offsetOfName(name)) |minutes| return minutes;
        } else switch (parsed.zone) {
            .none => {},
            .utc => return 0,
            .offset => |offset| if (!offset.has_seconds) {
                return @intCast(@divExact(offset.nanoseconds, units.Unit.minute.nanoseconds()));
            },
        }
    }
    return unknown(vm);
}

pub fn unknown(vm: *Vm) Error {
    return vm.throwJsError("RangeError", "Unknown time zone");
}

pub fn offsetOfName(name: []const u8) ?i16 {
    if (std.ascii.eqlIgnoreCase(name, "UTC")) return 0;
    return iso_text.parseOffsetMinutes(name);
}
