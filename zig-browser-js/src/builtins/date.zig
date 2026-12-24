//! Date. The clock is the virtual one of the `Vm`, and the time zone comes from
//! `Limits`, so that a page behaves the same everywhere.

const std = @import("std");
const common = @import("common.zig");
const convert = @import("../vm/convert.zig");
const date_format = @import("../dates/date_format.zig");
const date_parse = @import("../dates/date_parse.zig");
const install_fn = @import("install.zig");
const instances = @import("../vm/instances.zig");
const instant = @import("temporal/instant.zig");
const internal = @import("../value/internal.zig");
const time_value = @import("../dates/time_value.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Error = vm_mod.Error;
const Part = time_value.Part;
const Value = value.Value;
const Vm = vm_mod.Vm;
const Zone = time_value.Zone;
const arg = common.arg;
const native = common.native;

const nan: Value = .{ .number = std.math.nan(f64) };

const State = struct {
    time: f64,

    pub fn trace(_: *State, _: *internal.Visitor) void {}
};

pub const DateSlot = internal.Slot(State, "Date");

const Clock = enum { local, utc };

pub fn make(vm: *Vm) Error!Value {
    const proto = try vm.heap.newObject(vm.object_proto);
    vm.date_proto = proto;
    const ctor = try install_fn.hiddenConstructor(vm, "Date", 7, native(construct), null, proto);
    const statics = try install_fn.statics(vm, ctor);
    try install_fn.method(vm, statics, "now", 0, native(now));
    try install_fn.method(vm, statics, "parse", 1, native(parse));
    try install_fn.method(vm, statics, "UTC", 7, native(utc));

    const getters = .{
        .{ "FullYear", .year },   .{ "Month", .month },    .{ "Date", .day },
        .{ "Hours", .hour },      .{ "Minutes", .minute }, .{ "Seconds", .second },
        .{ "Milliseconds", .ms },
    };
    inline for (getters) |entry| {
        const name, const part = entry;
        inline for (.{ Clock.local, Clock.utc }) |clock| {
            const suffix = (if (clock == .utc) "UTC" else "") ++ name;
            try install_fn.method(vm, proto, "get" ++ suffix, 0, native(getter(part, clock)));
            try install_fn.method(vm, proto, "set" ++ suffix, comptime partsFrom(part).len, native(setter(part, clock)));
        }
    }
    try install_fn.method(vm, proto, "getDay", 0, native(weekday(.local)));
    try install_fn.method(vm, proto, "getUTCDay", 0, native(weekday(.utc)));
    try install_fn.method(vm, proto, "getTime", 0, native(getTime));
    try install_fn.method(vm, proto, "valueOf", 0, native(getTime));
    try install_fn.method(vm, proto, "setTime", 1, native(setTime));
    try install_fn.method(vm, proto, "getTimezoneOffset", 0, native(getTimezoneOffset));
    try install_fn.method(vm, proto, "getYear", 0, native(getYear));
    try install_fn.method(vm, proto, "setYear", 1, native(setYear));

    inline for (.{
        .{ "toString", .full },                  .{ "toDateString", .date },
        .{ "toTimeString", .time },              .{ "toUTCString", .utc },
        .{ "toLocaleString", .locale_full },     .{ "toLocaleDateString", .locale_date },
        .{ "toLocaleTimeString", .locale_time },
    }) |entry| {
        try install_fn.method(vm, proto, entry[0], 0, native(formatter(entry[1])));
    }
    // The same function under its old name.
    try proto.defineHidden(vm.heap.alloc(), "toGMTString", (try vm.findOwn(proto, "toUTCString")).?.val);
    try install_fn.method(vm, proto, "toISOString", 0, native(toIsoString));
    try install_fn.method(vm, proto, "toJSON", 1, native(toJson));
    try install_fn.method(vm, proto, "toTemporalInstant", 0, native(toTemporalInstant));

    const to_primitive = try vm.heap.newBuiltin("[Symbol.toPrimitive]", native(toPrimitive), null, 1);
    _ = try proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_to_primitive, .readOnly(.{ .native_fn = to_primitive }));
    return .{ .native_fn = ctor };
}

fn clockNow(vm: *const Vm) f64 {
    return time_value.clip(@floatFromInt(vm.virtual_now_ms));
}

fn now(vm: *Vm, _: Value, _: []const Value) Error!Value {
    return .{ .number = @floatFromInt(vm.virtual_now_ms) };
}

fn construct(vm: *Vm, _: Value, args: []const Value) Error!Value {
    const new_target = instances.takeNewTarget(vm);
    if (new_target == .undefined) return format(vm, clockNow(vm), .full);
    const time = switch (args.len) {
        0 => clockNow(vm),
        1 => if (DateSlot.of(args[0])) |other| other.time else time: {
            const prim = try vm.toPrimitive(args[0], .default);
            if (prim == .string) break :time try parseText(vm, prim.string.bytes);
            break :time time_value.clip(try vm.toNumber(prim));
        },
        else => time_value.clip(vm.limits.time_zone.toUtc(try fromArgs(vm, args))),
    };
    return DateSlot.create(vm, try instances.instanceProto(vm, new_target, .date_proto), .{ .time = time });
}

/// The time that the arguments of `new Date(year, month, ...)` name.
fn fromArgs(vm: *Vm, args: []const Value) Error!f64 {
    var parts: time_value.Parts = .init(.{ .year = nan.number, .month = 0, .day = 1, .hour = 0, .minute = 0, .second = 0, .ms = 0 });
    for (&parts.values, 0..) |*part, i| {
        if (i < args.len) part.* = try vm.toNumber(args[i]);
    }
    parts.set(.year, time_value.fullYear(parts.get(.year)));
    return time_value.combine(parts);
}

fn utc(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .number = time_value.clip(try fromArgs(vm, args)) };
}

fn parse(vm: *Vm, _: Value, args: []const Value) Error!Value {
    return .{ .number = try parseText(vm, (try vm.valueToString(arg(args, 0))).bytes) };
}

fn parseText(vm: *Vm, text: []const u8) Error!f64 {
    try vm.chargeText(text.len);
    return date_parse.parse(text, vm.limits.time_zone);
}

fn getTime(vm: *Vm, this: Value, _: []const Value) Error!Value {
    return .{ .number = (try DateSlot.need(vm, this)).time };
}

fn zoneOf(vm: *const Vm, clock: Clock) Zone {
    return if (clock == .utc) .{} else vm.limits.time_zone;
}

/// The fields of `this` on a clock, or null when its time is invalid.
fn fieldsOf(vm: *Vm, this: Value, clock: Clock) Error!?time_value.Fields {
    const time = (try DateSlot.need(vm, this)).time;
    return if (std.math.isNan(time)) null else time_value.fields(zoneOf(vm, clock).toLocal(time));
}

fn getter(comptime part: Part, comptime clock: Clock) common.Method {
    return struct {
        fn get(vm: *Vm, this: Value, _: []const Value) Error!Value {
            const fields = try fieldsOf(vm, this, clock) orelse return nan;
            return .{ .number = fields.parts().get(part) };
        }
    }.get;
}

fn weekday(comptime clock: Clock) common.Method {
    return struct {
        fn get(vm: *Vm, this: Value, _: []const Value) Error!Value {
            const fields = try fieldsOf(vm, this, clock) orelse return nan;
            return common.number(fields.weekday);
        }
    }.get;
}

/// The parts that a setter named after `first` takes: those after it in the same
/// half of a time value.
fn partsFrom(comptime first: Part) []const Part {
    const all = std.enums.values(Part);
    const start = @backingInt(first);
    return if (start < @backingInt(Part.hour)) all[start..@backingInt(Part.hour)] else all[start..];
}

fn setter(comptime first: Part, comptime clock: Clock) common.Method {
    return struct {
        fn set(vm: *Vm, this: Value, args: []const Value) Error!Value {
            const state = try DateSlot.need(vm, this);
            // The arguments are converted after this, which can change the date.
            const before = state.time;
            const taken = comptime partsFrom(first);
            var given: [taken.len]f64 = undefined;
            const count = std.math.clamp(args.len, 1, taken.len);
            for (given[0..count], 0..) |*n, i| n.* = try vm.toNumber(arg(args, i));
            if (std.math.isNan(before) and first != .year) return nan;

            const zone = zoneOf(vm, clock);
            var parts = time_value.fields(if (std.math.isNan(before)) 0 else zone.toLocal(before)).parts();
            for (given[0..count], taken[0..count]) |n, part| parts.set(part, n);
            return store(state, zone.toUtc(time_value.combine(parts)));
        }
    }.set;
}

fn store(state: *State, time: f64) Value {
    state.time = time_value.clip(time);
    return .{ .number = state.time };
}

fn setTime(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try DateSlot.need(vm, this);
    return store(state, try vm.toNumber(arg(args, 0)));
}

fn getTimezoneOffset(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const time = (try DateSlot.need(vm, this)).time;
    return .{ .number = (time - vm.limits.time_zone.toLocal(time)) / time_value.ms_per_minute };
}

fn getYear(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const fields = try fieldsOf(vm, this, .local) orelse return nan;
    return .{ .number = @floatFromInt(fields.date.year - 1900) };
}

fn setYear(vm: *Vm, this: Value, args: []const Value) Error!Value {
    const state = try DateSlot.need(vm, this);
    const before = state.time;
    const year = try vm.toNumber(arg(args, 0));
    const zone = vm.limits.time_zone;
    var parts = time_value.fields(if (std.math.isNan(before)) 0 else zone.toLocal(before)).parts();
    parts.set(.year, time_value.fullYear(year));
    return store(state, zone.toUtc(time_value.combine(parts)));
}

const Form = enum { full, date, time, utc, locale_full, locale_date, locale_time };

fn formatter(comptime form: Form) common.Method {
    return struct {
        fn text(vm: *Vm, this: Value, _: []const Value) Error!Value {
            return format(vm, (try DateSlot.need(vm, this)).time, form);
        }
    }.text;
}

fn format(vm: *Vm, time: f64, form: Form) Error!Value {
    if (std.math.isNan(time)) return .{ .string = try vm.heap.newString("Invalid Date") };
    const zone = vm.limits.time_zone;
    var date_buf: [date_format.max_len]u8 = undefined;
    var time_buf: [date_format.max_len]u8 = undefined;
    const date: []const u8, const separator: []const u8, const clock: []const u8 = switch (form) {
        .utc => return .{ .string = try vm.heap.newString(date_format.utc(&date_buf, time)) },
        .full => .{ date_format.date(&date_buf, time, zone), " ", date_format.timeOfDay(&time_buf, time, zone) },
        .date => .{ date_format.date(&date_buf, time, zone), "", "" },
        .time => .{ "", "", date_format.timeOfDay(&time_buf, time, zone) },
        .locale_full => .{ date_format.localeDate(&date_buf, time, zone), ", ", date_format.localeTime(&time_buf, time, zone) },
        .locale_date => .{ date_format.localeDate(&date_buf, time, zone), "", "" },
        .locale_time => .{ "", "", date_format.localeTime(&time_buf, time, zone) },
    };
    const has_zone = form == .full or form == .time;
    const text = try std.mem.concat(vm.backing, u8, &.{
        date, separator, clock, if (has_zone) " (" else "", if (has_zone) zone.name else "", if (has_zone) ")" else "",
    });
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

fn toIsoString(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const time = (try DateSlot.need(vm, this)).time;
    if (std.math.isNan(time)) return vm.throwJsError("RangeError", "Invalid time value");
    var buf: [date_format.max_len]u8 = undefined;
    return .{ .string = try vm.heap.newString(date_format.iso(&buf, time)) };
}

fn toTemporalInstant(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const time = (try DateSlot.need(vm, this)).time;
    if (std.math.isNan(time)) return vm.throwJsError("RangeError", "Invalid time value");
    return instant.fromMilliseconds(vm, time);
}

fn toJson(vm: *Vm, this: Value, _: []const Value) Error!Value {
    const obj = try vm.toObject(this);
    const prim = try vm.toPrimitive(obj, .number);
    if (prim == .number and !std.math.isFinite(prim.number)) return .null_val;
    return vm.callValue(try vm.getNamed(obj, "toISOString"), obj, &.{});
}

fn toPrimitive(vm: *Vm, this: Value, args: []const Value) Error!Value {
    if (!this.isObjectLike()) return vm.throwJsError("TypeError", "Date.prototype[Symbol.toPrimitive] called on a primitive value");
    const hint = arg(args, 0);
    if (hint == .string) {
        const text = hint.string.bytes;
        if (std.mem.eql(u8, text, "number")) return convert.ordinaryToPrimitive(vm, this, .number);
        if (std.mem.eql(u8, text, "string") or std.mem.eql(u8, text, "default")) return convert.ordinaryToPrimitive(vm, this, .string);
    }
    return vm.throwJsError("TypeError", "Invalid hint for Date.prototype[Symbol.toPrimitive]");
}
