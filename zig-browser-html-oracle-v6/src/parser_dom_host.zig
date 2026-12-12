//! Shared VM adapter for parser-time, inline classic-script DOM access.
//! There is no transport, event loop, or document.write capability. Keep new
//! consumers on the same bindings instead of making a second browser host.
const std = @import("std");

pub const MutationPolicy = enum { observation, local_styled };

pub fn Adapter(comptime browser: type, comptime vm: type) type {
    return struct {
        const Self = @This();
        state: vm.State = .{},
        invoked: bool = false,
        mutation_policy: MutationPolicy = .observation,

        const Invocation = struct { tree: browser.ScriptTree, policy: MutationPolicy };

        pub fn run(ctx: *anyopaque, script: []const u8, tree: browser.ScriptTree) !void {
            const self: *Self = @ptrCast(@alignCast(ctx));
            // Keep the realm policy explicit until cross-script execution and
            // reentrant document.write are modeled together.
            if (self.invoked) return error.UnsupportedCrossScriptDomRealm;
            self.invoked = true;
            var borrowed: Invocation = .{ .tree = tree, .policy = self.mutation_policy };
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
            return invocation(ctx).tree;
        }

        fn invocation(ctx: *anyopaque) *Invocation {
            return @ptrCast(@alignCast(ctx));
        }

        fn localAttribute(name: []const u8) bool {
            return std.ascii.eqlIgnoreCase(name, "id") or std.ascii.eqlIgnoreCase(name, "class") or
                std.ascii.eqlIgnoreCase(name, "role") or std.ascii.startsWithIgnoreCase(name, "data-") or
                std.ascii.startsWithIgnoreCase(name, "aria-");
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
            const scope = invocation(ctx);
            if (scope.policy == .local_styled and !localAttribute(name)) return error.UnsupportedParserLiveAttribute;
            return scope.tree.setAttribute(@fromBackingInt(node), name, value);
        }
        fn remove(ctx: *anyopaque, node: u16) !void {
            const scope = invocation(ctx);
            const handle: browser.ScriptNode = @fromBackingInt(node);
            if (scope.policy == .local_styled and scope.tree.documentElement() == handle)
                return error.UnsupportedParserLiveRootMutation;
            return scope.tree.remove(handle);
        }
        fn appendToDocument(ctx: *anyopaque, node: u16) !void {
            const scope = invocation(ctx);
            if (scope.policy == .local_styled) return error.UnsupportedParserLiveRootMutation;
            return scope.tree.appendDocumentElement(@fromBackingInt(node));
        }
    };
}
