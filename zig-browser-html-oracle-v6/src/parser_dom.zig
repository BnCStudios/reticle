//! Explicit single-script parser-DOM diagnostic; no loader, event loop, or
//! document.write. Each installed capability is confined to this build.
const std = @import("std");
const browser = @import("browser_tree.zig");
const vm = @import("js_vm");
const Runner = browser.parser_dom_host.Adapter(browser, vm);

pub fn observe(allocator: std.mem.Allocator, source: []const u8, limits: browser.Limits) !browser.DocumentObservation {
    const run = try allocator.create(Runner);
    defer allocator.destroy(run);
    run.* = .{};
    return browser.observeDocumentWithParserTree(allocator, source, limits, .{ .ctx = run, .run = Runner.run });
}
