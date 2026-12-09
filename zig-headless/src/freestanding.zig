const std = @import("std");
const dom = @import("dom");

export fn boundary(ptr: [*]const u8, len: usize) usize {
    var backing: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&backing);
    const doc = dom.parse(fba.allocator(), ptr[0..len], .{ .bytes = 1024, .nodes = 16, .depth = 16 }) catch return 0;
    defer doc.deinit(fba.allocator());
    doc.assertInvariants();
    return doc.nodes.len;
}
