//! Detached tests: the runner supplies authenticated original.html in a temporary directory.
const std = @import("std");
const startup = @import("startup_plan.zig");
const imports = @import("import_map.zig");

fn expectRoute(map: *const imports.Map, spec: []const u8, wanted: []const u8) !void {
    const a = std.testing.allocator;
    const result = try map.lookup(a, spec);
    try std.testing.expect(result == .mapped);
    defer a.free(result.mapped);
    try std.testing.expectEqualStrings(wanted, result.mapped);
}

test "original typed script roster binds first Three module import and holds remaining code" {
    const a = std.testing.allocator;
    const doc = @embedFile("original.html");
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(doc, &sha, .{});
    try std.testing.expectEqualStrings("022a3727ba58f70020ab9a48ac27d510e4881426f75db6d5838f044e1ed18430", &std.fmt.bytesToHex(sha, .lower));
    var seen = try startup.collect(a, doc, sha, "/examples/webgl_geometry_cube.html");
    defer seen.deinit();
    try std.testing.expectEqual(@as(usize, 2), seen.declarations.len);
    try std.testing.expectEqual(startup.Kind.import_map, seen.declarations[0].kind);
    try std.testing.expectEqual(startup.Kind.module, seen.declarations[1].kind);
    const requested = seen.first_import orelse return error.ExpectedImport;
    try std.testing.expectEqualStrings("THREE", requested.local);
    try std.testing.expectEqualStrings("three", requested.specifier);
    try std.testing.expectEqualStrings("/build/three.module.js", requested.route);
    try std.testing.expect(std.mem.startsWith(u8, std.mem.trimStart(u8, requested.unparsed_tail, " \t\n\r\x0c"), "let camera, scene, renderer;"));
}

test "original single inline map binds three exact and addon prefix targets" {
    const doc = @embedFile("original.html");
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(doc, &digest, .{});
    try std.testing.expectEqualStrings("022a3727ba58f70020ab9a48ac27d510e4881426f75db6d5838f044e1ed18430", &std.fmt.bytesToHex(digest, .lower));
    // Test extraction only; a real intake must supply the HTML raw-text
    // and effective document base, using parsed script element ownership.
    const open = "<script type=\"importmap\">";
    const i = (std.mem.indexOf(u8, doc, open) orelse return error.MissingOriginalImportMap) + open.len;
    const j = std.mem.indexOf(u8, doc[i..], "</script>") orelse return error.MissingOriginalImportMap;
    var map = try imports.Map.parse(std.testing.allocator, doc[i..][0..j], "/examples/webgl_geometry_cube.html");
    defer map.deinit();
    try expectRoute(&map, "three", "/build/three.module.js");
    try expectRoute(&map, "three/addons/controls/OrbitControls.js", "/examples/jsm/controls/OrbitControls.js");
    try std.testing.expect((try map.lookup(std.testing.allocator, "three-extra")) == .unmapped);
}

