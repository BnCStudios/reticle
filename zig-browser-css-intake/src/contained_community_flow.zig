//! Compose independently measured flow contributions below a real parent
//! clip. Paint containment is not size containment.
const std = @import("std");
const guard = error.UnprovedCommunityFlow;
const bound = 8192 * 64;
pub const Source = struct {
    section: u16,
    stack: u16,
    body: u16,
    title: u16,
    gallery: u16,
    prose: u16,
    outro: u16,
    body_parent: u16,
    title_parent: u16,
    gallery_parent: u16,
    prose_parent: u16,
    outro_parent: u16,
};
pub const Input = struct {
    live_epoch: u32,
    measured_epoch: u32,
    inline64: u32,
    top_border64: u32,
    outer_before64: u32,
    title_block64: u32,
    gallery_block64: u32,
    prose_block64: u32,
    stack_gap64: u32,
    outro_before64: u32,
    outro_block64: u32,
    outro_after64: u32,
    outer_after64: u32,
    owning_paint_containment: bool,
    equal_flow_clip_and_material_scope: bool,
};
pub const Used = struct {
    title_start64: u32,
    gallery_start64: u32,
    prose_start64: u32,
    outro_start64: u32,
    section_block64: u32,
};
pub fn place(s: Source, p: Input) !Used {
    if (s.section == 0 or !(s.section < s.stack and s.stack < s.body and s.body < s.title and s.title < s.gallery and
        s.gallery < s.prose and s.prose < s.outro) or s.body_parent != s.stack or s.outro_parent != s.stack or
        s.title_parent != s.body or s.gallery_parent != s.body or s.prose_parent != s.body or
        !p.owning_paint_containment or !p.equal_flow_clip_and_material_scope or
        p.live_epoch == 0 or p.live_epoch != p.measured_epoch or p.inline64 == 0 or p.inline64 > bound)
        return guard;
    for ([_]u32{ p.top_border64, p.outer_before64, p.stack_gap64, p.outro_before64, p.outro_after64, p.outer_after64 }) |v|
        if (v > 512 * 64) return guard;
    for ([_]u32{ p.title_block64, p.gallery_block64, p.prose_block64, p.outro_block64 }) |v|
        if (v == 0 or v > bound) return guard;
    const top = p.top_border64 + p.outer_before64;
    const gallery = top + p.title_block64;
    const prose = gallery + p.gallery_block64;
    const outro = prose + p.prose_block64 + p.stack_gap64 + p.outro_before64;
    const before_next = outro + p.outro_block64 + p.outro_after64 + p.outer_after64;
    if (before_next > bound) return guard;
    return .{
        .title_start64 = top,
        .gallery_start64 = gallery,
        .prose_start64 = prose,
        .outro_start64 = outro,
        .section_block64 = before_next,
    };
}
test "retains real section extent and checks source and paint ownership" {
    const source: Source = .{
        .section = 3,
        .stack = 4,
        .body = 6,
        .title = 7,
        .gallery = 11,
        .prose = 18,
        .outro = 22,
        .body_parent = 4,
        .title_parent = 6,
        .gallery_parent = 6,
        .prose_parent = 6,
        .outro_parent = 4,
    };
    var p: Input = .{
        .live_epoch = 1,
        .measured_epoch = 1,
        .inline64 = 1280 * 64,
        .top_border64 = 64,
        .outer_before64 = 128 * 64,
        .title_block64 = 12262,
        .gallery_block64 = 32350,
        .prose_block64 = 9600,
        .stack_gap64 = 8 * 64,
        .outro_before64 = 80 * 64,
        .outro_block64 = 23025,
        .outro_after64 = 24 * 64,
        .outer_after64 = 128 * 64,
        .owning_paint_containment = true,
        .equal_flow_clip_and_material_scope = true,
    };
    const out = try place(source, p);
    try std.testing.expectEqual(@as(u32, 100853), out.section_block64);
    p.owning_paint_containment = false;
    try std.testing.expectError(guard, place(source, p));
}
