const std = @import("std");
const js_mod = @import("js");
const bridge_mod = @import("../bridge.zig");

const Vm = js_mod.vm.Vm;
const JsObject = js_mod.value.JsObject;
const JsString = js_mod.value.JsString;
const Bridge = bridge_mod.Bridge;

/// One DOM text mirrored into a script object property. So that little garbage is made, a new
/// string is made only when the text changed, and text that grows at its end shares one buffer.
pub const MirroredText = struct {
    /// String last written to the property. Any other value there was assigned by the page.
    js: ?*JsString = null,
    /// JS-heap buffer behind `js` once the text has grown; `tail_len` bytes of it are in use.
    tail: []u8 = &.{},
    tail_len: usize = 0,

    const min_tail_bytes: usize = 64;

    pub fn isUntouched(self: *const MirroredText, obj: *const JsObject, name: []const u8) bool {
        const current = obj.getOwn(name) orelse return false;
        return current == .string and current.string == self.js;
    }

    /// Text the page assigned to the property since the last `write`, or null.
    pub fn pageAssigned(self: *const MirroredText, vm: *Vm, obj: *const JsObject, name: []const u8) !?*JsString {
        const current = obj.getOwn(name) orelse return null;
        if (current == .string and current.string == self.js) return null;
        const text = try vm.valueToString(current);
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text.bytes)) return null;
        }
        return text;
    }

    pub fn write(self: *MirroredText, vm: *Vm, obj: *JsObject, name: []const u8, text: []const u8) !void {
        if (obj.getOwn(name)) |current| {
            // Also keeps a string the page itself assigned.
            if (current == .string and std.mem.eql(u8, current.string.bytes, text)) {
                self.js = current.string;
                return;
            }
        }
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text)) return obj.set(vm.heap.alloc(), name, .{ .string = js });
        }
        const fresh = try self.makeString(&vm.heap, text);
        self.js = fresh;
        try obj.set(vm.heap.alloc(), name, .{ .string = fresh });
    }

    /// Shared string for `text`, reusing the previous one when nothing changed.
    pub fn string(self: *MirroredText, heap: *js_mod.value.Heap, text: []const u8) !*JsString {
        if (self.js) |js| {
            if (std.mem.eql(u8, js.bytes, text)) return js;
        }
        const fresh = try self.makeString(heap, text);
        self.js = fresh;
        return fresh;
    }

    fn makeString(self: *MirroredText, heap: *js_mod.value.Heap, text: []const u8) !*JsString {
        const old = self.js orelse return heap.newString(text);
        const grew_a_little = text.len >= min_tail_bytes and text.len <= old.bytes.len * 2;
        if (!grew_a_little or !std.mem.startsWith(u8, text, old.bytes)) return heap.newString(text);
        const shape = js_mod.value.string.shapeOf(text);
        if (shape.changed) return heap.newString(text);

        const in_tail = self.tail.len > 0 and old.bytes.ptr == self.tail.ptr and old.bytes.len == self.tail_len;
        if (!in_tail or text.len > self.tail.len) {
            const capacity = text.len * 2;
            if (heap.string_bytes + capacity > heap.limits.max_string_bytes) return heap.newString(text);
            const grown = try heap.alloc().alloc(u8, capacity);
            heap.string_bytes += capacity;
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

const max_interned_strings: usize = 512;
const max_interned_bytes: usize = 32;

/// Shared JS string for short text that repeats, so that events do not fill the JS heap.
pub fn internString(self: *Bridge, text: []const u8) !*JsString {
    const heap = &self.js.inner.heap;
    if (text.len > max_interned_bytes) return heap.newString(text);
    if (self.interned.get(text)) |js| return js;
    const js = try heap.newString(text);
    if (self.interned.count() < max_interned_strings) try self.interned.put(self.allocator, js.bytes, js);
    return js;
}
