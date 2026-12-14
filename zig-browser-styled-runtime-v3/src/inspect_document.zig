//! Native post-parse DOM inspection with no navigation, resource loading,
//! user input, browser events, or persistence. Exactly one classic inline
//! script may edit the live parser tree in the DOM profile. A separate
//! insertion profile has no DOM effects outside document.write/writeln.
const std = @import("std");
const tree = @import("browser_tree");
const vm = @import("vm");

const Capability = enum { inert, @"inline-dom", @"inline-writes" };
const limits: tree.Limits = .{ .bytes = 64 * 1024, .nodes = 4096, .depth = 128 };
const Adapter = tree.parser_dom_host.Adapter(tree, vm);
const Writer = tree.parser_write_host.Adapter(vm);
const Response = struct {
    schema: []const u8 = "zig-document/1",
    capability: Capability,
    source_sha256: [64]u8,
    observation: tree.DocumentObservation,
};

pub fn run(init: std.process.Init, args: []const []const u8) !void {
    if (args.len != 1) return error.InvalidInspectDocumentArguments;
    const capability = std.meta.stringToEnum(Capability, args[0]) orelse return error.InvalidInspectDocumentArguments;

    var arena = std.heap.ArenaAllocator.init(init.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var input_buffer: [4096]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &input_buffer);
    const source = stdin.interface.allocRemaining(a, .limited(limits.bytes + 1)) catch |err| switch (err) {
        error.StreamTooLong => return error.InputTooLarge,
        else => return err,
    };

    const result = try inspect(a, source, capability);
    // No bytes are written before parser validation and execution finish.
    // The arena and host die together on both success and refusal.
    var output_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(result, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}

fn inspect(a: std.mem.Allocator, source: []const u8, capability: Capability) !Response {
    const observation = switch (capability) {
        .inert => try tree.observeDocument(a, source, limits),
        .@"inline-dom" => try inspectInline(a, source),
        .@"inline-writes" => try inspectWrites(a, source),
    };
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    return .{ .capability = capability, .source_sha256 = std.fmt.bytesToHex(digest, .lower), .observation = observation };
}

fn inspectInline(a: std.mem.Allocator, source: []const u8) !tree.DocumentObservation {
    // The VM state is large; keeping it in the document arena avoids placing
    // the adapter on the browser's callers' stacks.
    const adapter = try a.create(Adapter);
    adapter.* = .{ .observe_forms = true };
    return tree.observeDocumentWithParserTree(a, source, limits, .{ .ctx = adapter, .run = Adapter.run });
}

fn inspectWrites(a: std.mem.Allocator, source: []const u8) !tree.DocumentObservation {
    const writer = try a.create(Writer);
    writer.* = .{};
    return tree.observeDocumentWithParserWrites(a, source, limits, .{ .ctx = writer, .run = Writer.run });
}

test {
    _ = @import("form_collection_realm_test.zig");
}
