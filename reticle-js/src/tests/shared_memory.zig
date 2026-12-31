//! SharedArrayBuffer and Atomics in an agent that shares memory with nobody.

const expectAll = @import("date.zig").expectAll;
const expectLog = @import("promise_protocol.zig").expectLog;

test "SharedArrayBuffer" {
    try expectAll(.{}, &.{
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

test "the embedder can leave SharedArrayBuffer out" {
    try expectAll(.{ .shared_memory = false }, &.{
        .{ "typeof SharedArrayBuffer", "undefined" },
        .{ "typeof Atomics", "object" },
    });
}

test "Atomics: reading and changing elements" {
    try expectAll(.{}, &.{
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
    try expectAll(.{}, &.{
        .{ "Atomics.notify(new Int32Array(1), 0)", "0" },
        // The only agent cannot stop.
        .{ "Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 0)", "TypeError" },
        .{ "Atomics.waitAsync(new Int32Array(new SharedArrayBuffer(4)), 0, 1).value", "not-equal" },
        .{ "Atomics.waitAsync(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 0).value", "timed-out" },
        .{ "Atomics.waitAsync(new Int32Array(4), 0, 0)", "TypeError" },
    });
    try expectLog(
        \\const a = new Int32Array(new SharedArrayBuffer(8));
        \\for (const n of [1, 2, 3]) { const w = Atomics.waitAsync(a, 0, 0); log(w.async); w.value.then((x) => log(n + x)); }
        \\log(Atomics.notify(a, 1)); log(Atomics.notify(a, 0, 2)); log(Atomics.notify(a, 0)); log(Atomics.notify(a, 0));
    , "true,true,true,0,2,1,0,1ok,2ok,3ok");
}
