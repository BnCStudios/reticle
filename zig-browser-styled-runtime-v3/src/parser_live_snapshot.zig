//! Runtime owner for the no-resource, initial parser DOM render. The realm
//! is scoped to the parse; it does not survive into the published snapshot.
const std = @import("std");
const tree = @import("browser_tree");
const vm = @import("vm");
const paint = @import("painter");
const layout = @import("layout");
const Adapter = tree.parser_dom_host.Adapter(tree, vm);

pub fn snapshot(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: paint.Preferences, receipt: *paint.Certification, out: *std.Io.Writer) !void {
    const adapter = try allocator.create(Adapter);
    defer allocator.destroy(adapter);
    adapter.* = .{ .mutation_policy = .local_styled };
    return paint.snapshotRecoveredParserLive(allocator, source, options, prefs, receipt, .{
        .ctx = adapter,
        .run = Adapter.run,
    }, out);
}
