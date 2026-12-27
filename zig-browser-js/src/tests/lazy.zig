const std = @import("std");
const js = @import("../root.zig");
const date_tests = @import("date.zig");
const lazy = @import("../builtins/lazy.zig");

const testing = std.testing;
const expectAll = date_tests.expectAll;

/// Each case in an engine of its own, where nothing was made yet.
fn expectEach(cases: []const [2][]const u8) !void {
    for (cases) |case| try expectAll(.{}, &.{case});
}

test "lazy: script finds the values as if they were always there" {
    const describe = "(d => [typeof d.value, d.writable, d.enumerable, d.configurable, d.value === Temporal.Instant].join())(Object.getOwnPropertyDescriptor(Temporal, 'Instant'))";
    try expectEach(&.{
        .{ "typeof Date + typeof Temporal", "functionobject" },
        .{ "Date === Date && Temporal === Temporal && Temporal.Instant === Temporal.Instant", "true" },
        .{ "Date.prototype.constructor === Date", "true" },
        .{ describe, "function,true,false,true,true" },
        .{ "Object.values(Object.getOwnPropertyDescriptors(Temporal)).some(d => d.value === undefined)", "false" },
        .{ "'Instant' in Temporal && Object.hasOwn(Temporal, 'Instant') && 'Instant' in Object.create(Temporal)", "true" },
        .{ "Object.create(Temporal).Instant === Temporal.Instant && !Object.hasOwn(Object.create(Temporal), 'Instant')", "true" },
        .{ "(names => (Temporal.Instant, String(Object.getOwnPropertyNames(Temporal)) === String(names) && names[0]))(Object.getOwnPropertyNames(Temporal))", "Duration" },
        .{ "Object.keys(Temporal).length", "0" },
        .{ "(({ Instant, Nothing = 1 }) => typeof Instant + Nothing)(Temporal)", "function1" },
        .{ "Reflect.get(Temporal, 'Duration').name", "Duration" },
        .{ "new Proxy(Temporal, {}).Duration.name", "Duration" },
    });
}

test "lazy: writing, deleting and defining again" {
    try expectEach(&.{
        .{ "(Temporal.Instant = 3, Temporal.Instant)", "3" },
        .{ "delete Temporal.Instant && !('Instant' in Temporal) && Temporal.Instant", "undefined" },
        .{ "(Object.defineProperty(Temporal, 'Instant', { value: 4 }), JSON.stringify(Object.getOwnPropertyDescriptor(Temporal, 'Instant')))", "{\"value\":4,\"writable\":true,\"enumerable\":false,\"configurable\":true}" },
        .{ "(Object.defineProperty(Temporal, 'Instant', { enumerable: true }), Object.entries(Temporal)[0][1].name)", "Instant" },
        .{ "(Object.defineProperty(Temporal, 'Instant', { get: () => 5 }), Temporal.Instant)", "5" },
        .{ "(Object.defineProperty(Temporal, 'Instant', { enumerable: true }), Object.assign({}, Temporal).Instant === Temporal.Instant)", "true" },
        .{ "(Object.defineProperty(Temporal, 'Instant', { enumerable: true }), { ...Temporal }.Instant === Temporal.Instant)", "true" },
        .{ "(Object.freeze(Temporal), Temporal.Instant.name)", "Instant" },
        .{ "Object.defineProperty(Object.freeze(Temporal), 'Instant', { value: undefined })", "TypeError" },
        .{ "Object.defineProperty(Object.freeze(Temporal), 'Instant', { value: Temporal.Instant }) === Temporal", "true" },
        .{ "(Object.setPrototypeOf(Reflect, Temporal), Reflect.Instant = 6, [typeof Temporal.Instant, Reflect.Instant])", "function,6" },
        .{ "(Date = 7, Date)", "7" },
        .{ "delete Date && typeof Date", "undefined" },
        .{ "(delete Temporal, (() => { try { return Temporal } catch (e) { return e.name } })())", "ReferenceError" },
    });
    for ([_][2][]const u8{
        .{ "var Date = 8; Date", "8" },
        .{ "function Date() { return 9 } Date()", "9" },
        .{ "let Date = 10; Date", "10" },
        .{ "var Date; typeof Date", "function" },
    }) |case| {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const res = try eng.eval(case[0]);
        const text = try eng.inner.valueToString(res);
        try testing.expectEqualStrings(case[1], text.bytes);
    }
}

test "lazy: globals are properties of the global object" {
    try expectEach(&.{
        .{ "globalThis.Date === Date", "true" },
        .{ "(d => [typeof d.value, d.writable, d.enumerable, d.configurable, d.value === Date].join())(Object.getOwnPropertyDescriptor(globalThis, 'Date'))", "function,true,false,true,true" },
        .{ "(Object.defineProperty(globalThis, 'Date', { enumerable: true }), Object.keys(globalThis).includes('Date') && Date.name)", "Date" },
        .{ "(Object.defineProperty(globalThis, 'Date', { get: () => 5, configurable: true }), Date)", "5" },
        .{ "(function () { 'use strict'; Date = 6; })() || globalThis.Date", "6" },
        .{ "delete globalThis.Date && typeof Date", "undefined" },
        .{ "[typeof Date, typeof Date, Date === Date].join()", "function,function,true" },
        .{ "Object.create(globalThis).Date === Date", "true" },
    });
}

test "lazy: the embedder reads a global that was not made" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const made = (try eng.getGlobal("Date")).?;
    try testing.expect(made == .native_fn);
    try testing.expectEqual(made.native_fn, (try eng.eval("Date")).native_fn);
}

test "lazy: an engine makes nothing that is not used" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const made = &eng.inner.realm.lazy_made;
    _ = try eng.eval("'Temporal'.length; var Date, Temporal;");
    for (made.values) |val| try testing.expectEqual(null, val);
    _ = try eng.eval("Object.getOwnPropertyNames(Temporal); 'Instant' in Temporal");
    try testing.expect(made.get(.temporal) != null);
    try testing.expectEqual(null, made.get(.date));
    try testing.expectEqual(null, made.get(.temporal_duration));
    try testing.expectEqual(null, eng.inner.realm.temporal_duration_proto);
}

test "lazy: native code and script get the same built-in" {
    var eng = try js.Engine.init(testing.allocator, .{});
    defer eng.deinit();
    const proto = try lazy.proto(&eng.inner, .temporal_instant_proto);
    try testing.expectEqual(null, eng.inner.realm.lazy_made.get(.temporal));
    try testing.expectEqual(proto, (try eng.eval("Temporal.Instant.prototype")).object);
    // One that script removed is still there for native code.
    try expectAll(.{}, &.{
        .{ "(delete Temporal.Duration, new Temporal.Instant(0n).until(new Temporal.Instant(5n)).toString())", "PT0.000000005S" },
        .{ "(delete Temporal, delete Date, new (structuredClone([]).constructor)().length)", "0" },
    });
}

test "lazy: a built-in that did not fit into the heap is made again" {
    var room: usize = 0;
    while (true) : (room += 1) {
        var eng = try js.Engine.init(testing.allocator, .{});
        defer eng.deinit();
        const heap = &eng.inner.heap;
        const usual = heap.limits.max_heap_objects;
        heap.limits.max_heap_objects = heap.object_count + room;
        const proto = lazy.proto(&eng.inner, .date_proto);
        heap.limits.max_heap_objects = usual;
        const failed = if (proto) |_| false else |err| failed: {
            try testing.expectEqual(error.HeapLimitExceeded, err);
            try testing.expectEqual(null, eng.inner.realm.date_proto);
            try testing.expectEqual(null, eng.inner.realm.lazy_made.get(.date));
            break :failed true;
        };
        const res = try eng.eval("new Date(Date.UTC(2020, 1)).toISOString() + typeof Date.prototype.toTemporalInstant");
        try testing.expectEqualStrings("2020-02-01T00:00:00.000Zfunction", res.string.bytes);
        if (!failed) break;
    }
    // It is made of a function for each method.
    try testing.expect(room > 40);
}
