const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");

const JsString = js_mod.value.JsString;
const Bridge = bridge_mod.Bridge;

/// The string that script gets for one text of the document. So that little garbage is made, a new
/// string is made only when the text changed, and text that grows at its end shares one buffer.
pub const SharedText = struct {
    js: ?*JsString = null,
    /// JS-heap buffer behind `js` once the text has grown; `tail_len` bytes of it are in use.
    tail: []u8 = &.{},
    tail_len: usize = 0,

    const min_tail_bytes: usize = 64;

    /// Shared string for `text`, reusing the previous one when nothing changed.
    pub fn string(self: *SharedText, heap: *js_mod.value.Heap, text: []const u8) !*JsString {
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text)) return js;
        }
        const fresh = try self.makeString(heap, text);
        self.js = fresh;
        return fresh;
    }

    fn makeString(self: *SharedText, heap: *js_mod.value.Heap, text: []const u8) !*JsString {
        const old = self.js orelse return heap.newString(text);
        const grew_a_little = text.len >= min_tail_bytes and text.len <= old.bytes.len * 2;
        if (!grew_a_little or !std.mem.startsWith(u8, text, old.bytes)) return heap.newString(text);
        const shape = js_mod.value.string.shapeOf(text);
        if (shape.changed) return heap.newString(text);

        const in_tail = self.tail.len > 0 and old.bytes.ptr == self.tail.ptr and old.bytes.len == self.tail_len;
        if (!in_tail or text.len > self.tail.len) {
            const capacity = text.len * 2;
            if (heap.string_bytes + capacity > heap.limits.max_string_bytes) return heap.newString(text);
            const grown = try heap.takeText(capacity);
            @memcpy(grown[0..old.bytes.len], old.bytes);
            self.tail = grown;
        }
        // Strings the page already holds end at or before `old.bytes.len`, so they never change.
        @memcpy(self.tail[old.bytes.len..text.len], text[old.bytes.len..]);
        self.tail_len = text.len;
        try heap.countObj();
        const fresh = try heap.alloc().create(JsString);
        fresh.* = .{ .bytes = self.tail[0..text.len], .len = shape.units };
        return fresh;
    }
};

/// A new string for text of any length, which script pays for. New memory for it and looking through
/// it takes as long as copying it three times.
pub fn newCharged(vm: *js_mod.vm.Vm, text: []const u8) !*JsString {
    try vm.chargeBytes(3 *| text.len);
    return vm.heap.newString(text);
}

const max_interned_strings: usize = 512;
const max_interned_bytes: usize = 32;

/// Shared JS string for short text that repeats, so that events do not fill the JS heap.
pub fn internString(self: *Bridge, text: []const u8) !*JsString {
    const heap = &self.js.inner.heap;
    if (text.len > max_interned_bytes) return heap.newString(text);
    if (self.shared.interned.get(text)) |js| return js;
    const js = try heap.newString(text);
    if (self.shared.interned.count() < max_interned_strings) try self.shared.interned.put(self.allocator, js.bytes, js);
    return js;
}
