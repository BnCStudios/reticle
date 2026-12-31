//! SharedArrayBuffer and Atomics in an agent that shares memory with nobody.

const std = @import("std");
const js = @import("../root.zig");
const expectAll = @import("date.zig").expectAll;
const expectLogWith = @import("promise_protocol.zig").expectLogWith;

const testing = std.testing;
const shared: js.Limits = .{ .shared_memory = true };

test "SharedArrayBuffer" {
    try expectAll(shared, &.{
        .{ "new SharedArrayBuffer(8).byteLength", "8" },
        .{ "new SharedArrayBuffer(8, { maxByteLength: 16 }).growable", "true" },
        .{ "(() => { const b = new SharedArrayBuffer(8, { maxByteLength: 16 }); const u = new Uint8Array(b); b.grow(12); return [b.byteLength, u.length, b.maxByteLength] })()", "12,12,16" },
        .{ "new SharedArrayBuffer(8, { maxByteLength: 16 }).grow(4)", "RangeError" },
        .{ "new SharedArrayBuffer(8).grow(8)", "TypeError" },
        .{ "SharedArrayBuffer(8)", "TypeError" },
        .{ "Object.prototype.toString.call(new SharedArrayBuffer(1))", "[object SharedArrayBuffer]" },
        .{ "new SharedArrayBuffer(8).slice(2, 5).byteLength", "3" },
        // Neither class takes the buffers of the other.
        .{ "ArrayBuffer.prototype.slice.call(new SharedArrayBuffer(8))", "TypeError" },
        .{ "Object.getOwnPropertyDescriptor(SharedArrayBuffer.prototype, 'byteLength').get.call(new ArrayBuffer(8))", "TypeError" },
        .{ "ArrayBuffer.prototype.transfer.call(new SharedArrayBuffer(8))", "TypeError" },
        .{ "new DataView(new SharedArrayBuffer(8)).byteLength", "8" },
    });
}

test "SharedArrayBuffer is only there when the embedder asks for it" {
    try expectAll(.{}, &.{
        .{ "typeof SharedArrayBuffer", "undefined" },
        .{ "typeof Atomics", "object" },
    });
}

test "Atomics: reading and changing elements" {
    try expectAll(shared, &.{
        .{ "(() => { const a = new Int8Array(2); return [Atomics.add(a, 0, 127), Atomics.add(a, 0, 2), a[0], Atomics.sub(a, 1, 1), a[1]] })()", "0,127,-127,0,-1" },
        .{ "(() => { const a = new Uint32Array([12]); return [Atomics.and(a, 0, 10), Atomics.or(a, 0, 1), Atomics.xor(a, 0, 8), Atomics.load(a, 0)] })()", "12,8,9,1" },
        .{ "(() => { const a = new BigInt64Array(1); return [Atomics.store(a, 0, 5n), Atomics.exchange(a, 0, 6n), Atomics.compareExchange(a, 0, 6n, 7n), Atomics.compareExchange(a, 0, 6n, 8n), a[0]] })()", "5,5,6,7,7" },
        .{ "Object.is(Atomics.store(new Int32Array(1), 0, -0), 0)", "true" },
        .{ "Atomics.add(new Float64Array(1), 0, 1)", "TypeError" },
        .{ "Atomics.add(new Uint8ClampedArray(1), 0, 1)", "TypeError" },
        .{ "Atomics.load(new Int32Array(1), 1)", "RangeError" },
        .{ "Atomics.load([1], 0)", "TypeError" },
        .{ "[1, 2, 4, 8, 3].map((n) => Atomics.isLockFree(n))", "true,true,true,true,false" },
        .{ "Object.prototype.toString.call(Atomics)", "[object Atomics]" },
    });
}

test "Atomics: waiting" {
    try expectAll(shared, &.{
        .{ "Atomics.notify(new Int32Array(1), 0)", "0" },
        // The only agent cannot stop.
        .{ "Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 0)", "TypeError" },
        .{ "Atomics.waitAsync(new Int32Array(new SharedArrayBuffer(4)), 0, 1).value", "not-equal" },
        .{ "Atomics.waitAsync(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 0).value", "timed-out" },
        .{ "Atomics.waitAsync(new Int32Array(4), 0, 0)", "TypeError" },
    });
    try expectLogWith(shared,
        \\const a = new Int32Array(new SharedArrayBuffer(8));
        \\for (const n of [1, 2, 3]) { const w = Atomics.waitAsync(a, 0, 0); log(w.async); w.value.then((x) => log(n + x)); }
        \\log(Atomics.notify(a, 1)); log(Atomics.notify(a, 0, 2)); log(Atomics.notify(a, 0)); log(Atomics.notify(a, 0));
    , "true,true,true,0,2,1,0,1ok,2ok,3ok");
}

test "Atomics: waking some leaves the others in their order" {
    try expectLogWith(shared,
        \\const a = new Int32Array(new SharedArrayBuffer(8));
        \\for (let n = 0; n < 8; n++) Atomics.waitAsync(a, n % 2, 0).value.then((x) => log(n + x));
        \\log(Atomics.notify(a, 0, 2)); log(Atomics.notify(a, 1, 1)); log(Atomics.notify(a, 1, 0)); log(Atomics.notify(a, 0)); log(Atomics.notify(a, 1));
    , "2,1,0,2,3,0ok,2ok,1ok,4ok,6ok,3ok,5ok,7ok");
}

test "Atomics: waiting ends in time, and waking many is charged" {
    var vm = try js.vm.Vm.init(testing.allocator, shared);
    defer vm.deinit();
    _ = try vm.eval(
        \\var out = [], a = new Int32Array(new SharedArrayBuffer(4));
        \\for (const t of [5, 20, 5, undefined, 10]) Atomics.waitAsync(a, 0, 0, t).value.then((x) => out.push(t + x));
    );
    vm.advanceNowMs(10);
    try vm.drainMicrotasks();
    const out = try vm.eval("out.push(Atomics.notify(a, 0)); out.join()");
    try testing.expectEqualStrings("5timed-out,5timed-out,10timed-out,2", out.string.bytes);

    _ = try vm.eval("for (let i = 0; i < 16000; i++) Atomics.waitAsync(a, 0, 0);");
    const before = vm.instruction_count;
    _ = try vm.eval("Atomics.notify(a, 0)");
    // One element for looking at each, and eight for waking it.
    try testing.expect(vm.instruction_count - before >= 9 * 16000 / 16);
    try testing.expectEqual(0, vm.waiters.items.len);
}

test "Atomics: jobs that are dropped as waiting ends are noted" {
    var limits = shared;
    limits.max_microtasks = 2;
    var vm = try js.vm.Vm.init(testing.allocator, limits);
    defer vm.deinit();
    _ = try vm.eval(
        \\var out = [], a = new Int32Array(new SharedArrayBuffer(4));
        \\for (const n of [1, 2]) Atomics.waitAsync(a, 0, 0, 1).value.then((x) => out.push(n + x));
        \\Promise.resolve().then(() => out.push("job")); Promise.resolve().then(() => out.push("job")); Promise.reject(7);
    );
    vm.advanceNowMs(1);
    // The job of the second one is too many.
    try testing.expectError(error.MicrotaskLimitExceeded, vm.drainMicrotasks());
    try testing.expectEqual(1, vm.microtask_drops);
    try testing.expectEqual(1, vm.unhandledRejections().len);
    try testing.expectEqual(0, vm.waiters.items.len);
    _ = try vm.eval("Promise.resolve().then(() => out.push('later'));");
    try vm.drainMicrotasks();
    const out = try vm.eval("out.join()");
    try testing.expectEqualStrings("later", out.string.bytes);
}
