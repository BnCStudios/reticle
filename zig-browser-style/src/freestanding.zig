const cascade = @import("cascade.zig");

export fn style_proof(source: [*]const u8, len: usize) u8 {
    const program = cascade.parse(source[0..len]) catch return 1;
    const resolved = program.compute(.{ .tag = "article", .classes = &.{"summary"} }) catch return 2;
    if (resolved.display == .none) return 3;
    return 0;
}
