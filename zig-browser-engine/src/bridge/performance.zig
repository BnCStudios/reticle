//! `performance` and the marks and measures that a page puts on its timeline.

const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");
const host_fn_mod = @import("host_fn.zig");

const Bridge = bridge_mod.Bridge;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Value = js_mod.Value;
const Vm = js_mod.vm.Vm;
const addHostAccessor = host_fn_mod.addHostAccessor;
const addHostMethod = host_fn_mod.addHostMethod;
const bridgeFromCtx = host_fn_mod.bridgeFromCtx;
const vmFromOpaque = host_fn_mod.vmFromOpaque;

/// Pages see no finer time, as in Chrome.
const resolution_us = 100;

const Kind = enum { mark, measure };

const Entry = struct {
    kind: Kind,
    name: *JsString,
    start: f64,
    duration: f64 = 0,
    detail: Value = .null_val,
};

/// The entries as script sees them, in the order they were added.
const Timeline = struct {
    entries: std.ArrayListUnmanaged(Value) = .empty,
};

const EntrySlot = js_mod.Slot(Entry, "PerformanceEntry");
const TimelineSlot = js_mod.Slot(Timeline, "Performance");

pub fn install(self: *Bridge) !void {
    const vm = &self.js.inner;
    const entry = try vm.heap.newObject(vm.realm.object_proto);
    try addHostAccessor(vm, entry, "name", self, field(.name), null);
    try addHostAccessor(vm, entry, "entryType", self, field(.entryType), null);
    try addHostAccessor(vm, entry, "startTime", self, field(.startTime), null);
    try addHostAccessor(vm, entry, "duration", self, field(.duration), null);
    try addHostMethod(vm, entry, "toJSON", self, entryToJson);
    try interface(self, "PerformanceEntry", entry, 0, illegalConstructor);

    inline for (.{ "PerformanceMark", "PerformanceMeasure" }, .{ &self.performance_mark_proto, &self.performance_measure_proto }, .{ 1, 0 }, .{ constructMark, illegalConstructor }) |name, place, length, constructor| {
        const proto = try vm.heap.newObject(entry);
        try addHostAccessor(vm, proto, "detail", self, field(.detail), null);
        try interface(self, name, proto, length, constructor);
        place.* = proto;
    }

    const proto = try vm.heap.newObject(vm.realm.object_proto);
    self.time_origin_ms = @floatFromInt(self.js.nowMs() -| std.math.lossyCast(i64, self.timers.nowMs()));
    try addHostAccessor(vm, proto, "timeOrigin", self, timeOrigin, null);
    try addHostMethod(vm, proto, "clearMarks", self, clearing(.mark));
    try addHostMethod(vm, proto, "clearMeasures", self, clearing(.measure));
    try addHostMethod(vm, proto, "getEntries", self, getEntries);
    try addHostMethod(vm, proto, "getEntriesByName", self, getEntriesByName);
    try addHostMethod(vm, proto, "getEntriesByType", self, getEntriesByType);
    try addHostMethod(vm, proto, "mark", self, addMark);
    try addHostMethod(vm, proto, "measure", self, addMeasure);
    try addHostMethod(vm, proto, "now", self, now);
    try addHostMethod(vm, proto, "toJSON", self, toJson);
    try interface(self, "Performance", proto, 0, illegalConstructor);

    const performance = try TimelineSlot.create(vm, proto, .{});
    try vm.setGlobal("performance", performance);
    try self.window_obj.?.set(vm.heap.alloc(), "performance", performance);
}

fn interface(self: *Bridge, comptime name: []const u8, proto: *JsObject, length: u8, comptime constructor: js_mod.NativeFnPtr) !void {
    const vm = &self.js.inner;
    try js_mod.install.toStringTag(vm, proto, name);
    const function = try js_mod.install.constructorCtx(vm, name, length, host_fn_mod.guarded(constructor), self, proto);
    try self.window_obj.?.set(vm.heap.alloc(), name, .{ .native_fn = function });
}

fn illegalConstructor(vm_p: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return vmFromOpaque(vm_p).throwJsError("TypeError", "Illegal constructor");
}

/// Milliseconds since the document began.
pub fn current(self: *const Bridge) f64 {
    return @as(f64, @floatFromInt(self.timers.nowUs() / resolution_us)) / (std.time.us_per_ms / resolution_us);
}

fn now(vm_p: *anyopaque, ctx: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    _ = try TimelineSlot.need(vmFromOpaque(vm_p), this);
    return .{ .number = current(bridgeFromCtx(ctx)) };
}

fn timeOrigin(vm_p: *anyopaque, ctx: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    _ = try TimelineSlot.need(vmFromOpaque(vm_p), this);
    return .{ .number = bridgeFromCtx(ctx).time_origin_ms };
}

fn toJson(vm_p: *anyopaque, ctx: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const object = try vm.heap.newObject(vm.realm.object_proto);
    try object.set(vm.heap.alloc(), "timeOrigin", try timeOrigin(vm_p, ctx, this, &.{}));
    return .{ .object = object };
}

const Field = enum { name, entryType, startTime, duration, detail };

fn field(comptime which: Field) js_mod.NativeFnPtr {
    return struct {
        fn get(vm_p: *anyopaque, _: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            return try read(vm, try EntrySlot.need(vm, this), which);
        }
    }.get;
}

fn read(vm: *Vm, entry: *const Entry, which: Field) !Value {
    return switch (which) {
        .name => .{ .string = entry.name },
        .entryType => .{ .string = try vm.heap.newString(@tagName(entry.kind)) },
        .startTime => .{ .number = entry.start },
        .duration => .{ .number = entry.duration },
        .detail => entry.detail,
    };
}

fn entryToJson(vm_p: *anyopaque, _: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const entry = try EntrySlot.need(vm, this);
    const object = try vm.heap.newObject(vm.realm.object_proto);
    for (std.enums.values(Field)) |which| try object.set(vm.heap.alloc(), @tagName(which), try read(vm, entry, which));
    return .{ .object = object };
}

// Marks

fn addMark(vm_p: *anyopaque, ctx: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const timeline = try TimelineSlot.need(vm, this);
    const mark = try newMark(vm, bridgeFromCtx(ctx), args);
    try timeline.entries.append(vm.heap.alloc(), mark);
    return mark;
}

fn constructMark(vm_p: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (vm.new_target == .undefined) return vm.throwJsError("TypeError", "Constructor PerformanceMark requires 'new'");
    return newMark(vm, bridgeFromCtx(ctx), args);
}

fn newMark(vm: *Vm, bridge: *Bridge, args: []const Value) !Value {
    if (args.len == 0) return vm.throwJsError("TypeError", "1 argument required, but only 0 present.");
    const name = try vm.valueToString(args[0]);
    var entry: Entry = .{ .kind = .mark, .name = name, .start = 0 };
    var start: Value = .undefined;
    if (try dictionary(vm, argument(args, 1))) |options| {
        entry.detail = try vm.getNamed(options, "detail");
        start = try vm.getNamed(options, "startTime");
        if (start != .undefined) start = .{ .number = try finite(vm, start) };
    }
    if (isTimingName(name.bytes)) return vm.throwJsError("SyntaxError", "The name is part of PerformanceTiming, and cannot be used as a name for a mark.");
    entry.start = if (start == .undefined) current(bridge) else start.number;
    if (entry.start < 0) return vm.throwJsError("TypeError", "The start time of a mark cannot be negative.");
    entry.detail = try copyDetail(vm, entry.detail);
    return EntrySlot.create(vm, bridge.performance_mark_proto.?, entry);
}

// Measures

const MeasureOptions = struct {
    detail: Value = .undefined,
    duration: ?f64 = null,
    end: ?Moment = null,
    start: ?Moment = null,
};

const Moment = union(enum) { time: f64, mark: *JsString };

fn addMeasure(vm_p: *anyopaque, ctx: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    const bridge = bridgeFromCtx(ctx);
    const timeline = try TimelineSlot.need(vm, this);
    if (args.len == 0) return vm.throwJsError("TypeError", "1 argument required, but only 0 present.");
    const name = try vm.valueToString(args[0]);

    var options: MeasureOptions = .{};
    const given = argument(args, 1);
    if (given.isNullish() or given.isObjectLike()) {
        if (try dictionary(vm, given)) |object| {
            options.detail = try vm.getNamed(object, "detail");
            const duration = try vm.getNamed(object, "duration");
            if (duration != .undefined) options.duration = try finite(vm, duration);
            options.end = try moment(vm, try vm.getNamed(object, "end"));
            options.start = try moment(vm, try vm.getNamed(object, "start"));
        }
    } else options.start = .{ .mark = try vm.valueToString(given) };
    const end_mark: ?Moment = if (argument(args, 2) == .undefined) null else .{ .mark = try vm.valueToString(args[2]) };

    if (given.isObjectLike() and (options.detail != .undefined or options.duration != null or options.end != null or options.start != null)) {
        if (end_mark != null) return vm.throwJsError("TypeError", "The options of a measure cannot be given together with an end mark.");
        if (options.start == null and options.end == null) return vm.throwJsError("TypeError", "The options of a measure need a start or an end.");
        if (options.start != null and options.end != null and options.duration != null) return vm.throwJsError("TypeError", "The options of a measure cannot have a start, an end and a duration.");
    }
    if (end_mark) |mark| options.end = mark;

    const end = if (options.end) |at|
        try resolve(vm, timeline, at)
    else if (options.duration != null and options.start != null)
        try resolve(vm, timeline, options.start.?) + options.duration.?
    else
        current(bridge);
    const start = if (options.start) |at|
        try resolve(vm, timeline, at)
    else if (options.duration) |duration|
        end - duration
    else
        0;
    const measure = try EntrySlot.create(vm, bridge.performance_measure_proto.?, .{
        .kind = .measure,
        .name = name,
        .start = start,
        .duration = end - start,
        .detail = try copyDetail(vm, options.detail),
    });
    try timeline.entries.append(vm.heap.alloc(), measure);
    return measure;
}

fn moment(vm: *Vm, val: Value) !?Moment {
    if (val == .undefined) return null;
    if (val == .number) return .{ .time = try finite(vm, val) };
    return .{ .mark = try vm.valueToString(val) };
}

fn resolve(vm: *Vm, timeline: *const Timeline, at: Moment) !f64 {
    const name = switch (at) {
        .time => |time| {
            if (time < 0) return vm.throwJsError("TypeError", "A time of a measure cannot be negative.");
            return time;
        },
        .mark => |name| name,
    };
    if (std.mem.eql(u8, name.bytes, "navigationStart")) return 0;
    if (isTimingName(name.bytes)) return vm.throwJsError("InvalidAccessError", "The time is not known.");
    var left = timeline.entries.items.len;
    while (left > 0) {
        left -= 1;
        try vm.chargeElements(1);
        const entry = EntrySlot.of(timeline.entries.items[left]).?;
        if (entry.kind == .mark and try sameText(vm, entry.name, name)) return entry.start;
    }
    return vm.throwJsError("SyntaxError", "There is no mark with this name.");
}

// The timeline

fn getEntries(vm_p: *anyopaque, _: ?*anyopaque, this: Value, _: []const Value) anyerror!Value {
    return list(vmFromOpaque(vm_p), this, null, null);
}

fn getEntriesByType(vm_p: *anyopaque, _: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "1 argument required, but only 0 present.");
    return list(vm, this, null, try vm.valueToString(args[0]));
}

fn getEntriesByName(vm_p: *anyopaque, _: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_p);
    if (args.len == 0) return vm.throwJsError("TypeError", "1 argument required, but only 0 present.");
    const name = try vm.valueToString(args[0]);
    return list(vm, this, name, if (argument(args, 1) == .undefined) null else try vm.valueToString(args[1]));
}

/// The entries called `name` of the type `kind`, by the time they start.
fn list(vm: *Vm, this: Value, name: ?*JsString, kind: ?*JsString) !Value {
    const timeline = try TimelineSlot.need(vm, this);
    const found = try vm.heap.newArray();
    for (timeline.entries.items) |val| {
        try vm.chargeElements(1);
        const entry = EntrySlot.of(val).?;
        if (kind) |wanted| if (!std.mem.eql(u8, wanted.bytes, @tagName(entry.kind))) continue;
        if (name) |wanted| if (!try sameText(vm, wanted, entry.name)) continue;
        try found.items.append(vm.heap.alloc(), val);
    }
    const count = found.items.items.len;
    try vm.chargeElements(count *| std.math.log2_int_ceil(usize, @max(count, 1)));
    std.sort.block(Value, found.items.items, {}, startsBefore);
    return .{ .array = found };
}

fn startsBefore(_: void, a: Value, b: Value) bool {
    return EntrySlot.of(a).?.start < EntrySlot.of(b).?.start;
}

fn clearing(comptime kind: Kind) js_mod.NativeFnPtr {
    return struct {
        fn clear(vm_p: *anyopaque, _: ?*anyopaque, this: Value, args: []const Value) anyerror!Value {
            const vm = vmFromOpaque(vm_p);
            const timeline = try TimelineSlot.need(vm, this);
            const name = if (argument(args, 0) == .undefined) null else try vm.valueToString(args[0]);
            try vm.chargeElements(timeline.entries.items.len);
            if (name) |wanted| try vm.chargeText(wanted.bytes.len *| timeline.entries.items.len);
            var kept: usize = 0;
            for (timeline.entries.items) |val| {
                const entry = EntrySlot.of(val).?;
                if (entry.kind == kind and (name == null or std.mem.eql(u8, name.?.bytes, entry.name.bytes))) continue;
                timeline.entries.items[kept] = val;
                kept += 1;
            }
            timeline.entries.items.len = kept;
            return .undefined;
        }
    }.clear;
}

// Arguments

fn argument(args: []const Value, index: usize) Value {
    return if (index < args.len) args[index] else .undefined;
}

/// `val` as the dictionary of an interface, or null when there is none.
fn dictionary(vm: *Vm, val: Value) !?Value {
    if (val.isNullish()) return null;
    if (!val.isObjectLike()) return vm.throwJsError("TypeError", "The options are not an object.");
    return val;
}

fn finite(vm: *Vm, val: Value) !f64 {
    const number = try vm.toNumber(val);
    if (!std.math.isFinite(number)) return vm.throwJsError("TypeError", "The time is not a finite number.");
    return number;
}

fn copyDetail(vm: *Vm, detail: Value) !Value {
    return if (detail.isNullish()) .null_val else try js_mod.structured_clone.clone(vm, detail);
}

fn sameText(vm: *Vm, a: *const JsString, b: *const JsString) !bool {
    if (a.bytes.len != b.bytes.len) return false;
    try vm.chargeText(a.bytes.len);
    return std.mem.eql(u8, a.bytes, b.bytes);
}

/// The attributes of `PerformanceTiming`, which are no names for marks.
fn isTimingName(name: []const u8) bool {
    return timing_names.has(name);
}

const timing_names: std.StaticStringMap(void) = .initComptime(.{
    .{"navigationStart"},            .{"unloadEventStart"},         .{"unloadEventEnd"},        .{"redirectStart"},
    .{"redirectEnd"},                .{"fetchStart"},               .{"domainLookupStart"},     .{"domainLookupEnd"},
    .{"connectStart"},               .{"connectEnd"},               .{"secureConnectionStart"}, .{"requestStart"},
    .{"responseStart"},              .{"responseEnd"},              .{"domLoading"},            .{"domInteractive"},
    .{"domContentLoadedEventStart"}, .{"domContentLoadedEventEnd"}, .{"domComplete"},           .{"loadEventStart"},
    .{"loadEventEnd"},
});
