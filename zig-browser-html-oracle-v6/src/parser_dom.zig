//! Explicit single-script parser-DOM diagnostic; no loader, event loop, or
//! document.write. Each installed capability is confined to this build.
const std = @import("std");
const browser = @import("browser_tree.zig");
const vm = @import("js_vm");

pub fn observe(allocator: std.mem.Allocator, source: []const u8, limits: browser.Limits) !browser.DocumentObservation {
    const run = try allocator.create(Runner);
    defer allocator.destroy(run);
    run.* = .{};
    return browser.observeDocumentWithParserTree(allocator, source, limits, .{ .ctx = run, .run = Runner.run });
}

const Runner = struct {
    state: vm.State = .{},
    invoked: bool = false,

    fn run(ctx: *anyopaque, script: []const u8, tree: browser.ScriptTree) !void {
        const self: *Runner = @ptrCast(@alignCast(ctx));
        // Keep the realm policy explicit until cross-script execution and
        // reentrant document.write are modeled together.
        if (self.invoked) return error.UnsupportedCrossScriptDomRealm;
        self.invoked = true;
        var borrowed = tree;
        _ = try self.state.run(script, .{ .ctx = &borrowed, .parser_dom = .{
            .ctx = &borrowed,
            .root = root,
            .by_id = byId,
            .by_tag = byTag,
            .count = count,
            .attribute = attribute,
            .set_attribute = setAttribute,
            .remove = remove,
            .append_to_document = appendToDocument,
        } });
    }

    fn borrow(ctx: *anyopaque) browser.ScriptTree {
        const tree: *browser.ScriptTree = @ptrCast(@alignCast(ctx));
        return tree.*;
    }

    fn id(node: ?browser.ScriptNode) ?u16 {
        return if (node) |handle| @backingInt(handle) else null;
    }
    fn root(ctx: *anyopaque) ?u16 {
        return id(borrow(ctx).documentElement());
    }
    fn byId(ctx: *anyopaque, key: []const u8) ?u16 {
        return id(borrow(ctx).getElementById(key));
    }
    fn byTag(ctx: *anyopaque, tag: []const u8, index: u32) ?u16 {
        return id(borrow(ctx).elementByTag(tag, index));
    }
    fn count(ctx: *anyopaque, tag: []const u8) usize {
        return borrow(ctx).countElementsByTag(tag);
    }
    fn attribute(ctx: *anyopaque, node: u16, name: []const u8) !?[]const u8 {
        return borrow(ctx).getAttribute(@fromBackingInt(node), name);
    }
    fn setAttribute(ctx: *anyopaque, node: u16, name: []const u8, value: []const u8) !void {
        return borrow(ctx).setAttribute(@fromBackingInt(node), name, value);
    }
    fn remove(ctx: *anyopaque, node: u16) !void {
        return borrow(ctx).remove(@fromBackingInt(node));
    }
    fn appendToDocument(ctx: *anyopaque, node: u16) !void {
        return borrow(ctx).appendDocumentElement(@fromBackingInt(node));
    }
};
