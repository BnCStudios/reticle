//! Native tests enter the real parser tree. No model or alternate owner is used.
const std = @import("std");
const browser = @import("browser_tree.zig");

fn handle(node: browser.ScriptNode) u16 {
    return @backingInt(node);
}

fn byId(tree: browser.ScriptTree, id: []const u8) !browser.ScriptNode {
    return tree.getElementById(id) orelse error.ExpectedAuthoredElement;
}

fn expectOwner(tree: browser.ScriptTree, child: browser.ScriptNode, form: ?u16, budget: *usize) !void {
    const observed = try tree.readForm(child, .owner, budget);
    try std.testing.expect(observed == .owner);
    try std.testing.expectEqual(form, observed.owner);
}

fn expectCount(tree: browser.ScriptTree, form: browser.ScriptNode, name: ?[]const u8, expected: usize, budget: *usize) !void {
    const observed = try tree.readForm(form, .{ .count = name }, budget);
    try std.testing.expect(observed == .count);
    try std.testing.expectEqual(expected, observed.count);
}

fn expectAt(tree: browser.ScriptTree, form: browser.ScriptNode, name: ?[]const u8, i: u32, expected: ?u16, budget: *usize) !void {
    const observed = try tree.readForm(form, .{ .at = .{ .index = i, .name = name } }, budget);
    try std.testing.expect(observed == .at);
    try std.testing.expectEqual(expected, observed.at);
}

test "live form ordered actual parser membership survives explicit owner rename and detachment" {
    const Observer = struct {
        fn run(_: *anyopaque, raw: []const u8, tree: browser.ScriptTree) !void {
            try std.testing.expectEqualStrings("observe", raw);
            tree.enableFormObservation();
            const form = try byId(tree, "f");
            const before = try byId(tree, "before");
            const child = try byId(tree, "child");
            const fieldset = try byId(tree, "group");
            const image = try byId(tree, "image");
            const disabled = try byId(tree, "disabled");
            const after = try byId(tree, "after");
            var budget: usize = 4096;

            try expectOwner(tree, image, handle(form), &budget);
            try expectOwner(tree, child, handle(form), &budget);
            try expectCount(tree, form, null, 5, &budget);
            try expectAt(tree, form, null, 0, handle(before), &budget);
            try expectAt(tree, form, null, 1, handle(disabled), &budget);
            try expectAt(tree, form, null, 2, handle(fieldset), &budget);
            try expectAt(tree, form, null, 3, handle(child), &budget);
            try expectAt(tree, form, null, 4, handle(after), &budget);
            try expectAt(tree, form, null, 5, null, &budget);
            const duplicate = try tree.readForm(form, .{ .named = "dup" }, &budget);
            try std.testing.expect(duplicate == .named and duplicate.named == .multiple);
            try expectAt(tree, form, "dup", 1, handle(child), &budget);
            // A single element matching both ID and name is one member.
            const single = try tree.readForm(form, .{ .named = "after" }, &budget);
            try std.testing.expect(single == .named and single.named == .one);
            try std.testing.expectEqual(handle(after), single.named.one);

            try tree.setAttribute(form, "id", "renamed");
            try expectOwner(tree, before, null, &budget);
            try expectCount(tree, form, null, 3, &budget);
            try expectCount(tree, form, "dup", 1, &budget);
            try expectAt(tree, form, "dup", 0, handle(child), &budget);
            try tree.setAttribute(form, "id", "f");
            try expectCount(tree, form, null, 5, &budget);
            try tree.remove(form);
            try expectOwner(tree, child, handle(form), &budget);
            try expectOwner(tree, before, null, &budget);
            try expectCount(tree, form, null, 3, &budget);
            try expectAt(tree, form, null, 2, handle(child), &budget);
        }
    };
    var context: u8 = 0;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    _ = try browser.observeDocumentWithParserTree(arena.allocator(),
        "<!doctype html><input id=before name=dup form=f><form id=f>" ++
        "<input id=disabled disabled><input id=image type=IMAGE>" ++
        "<fieldset id=group><input id=child name=dup></fieldset>" ++
        "<template><input id=inert name=dup></template></form><input id=after name=after form=f>" ++
        "<script>observe</script>", .{}, .{ .ctx = &context, .run = Observer.run });
}

test "live form parser pointer preserves authored non-ancestor provenance until the owner moves" {
    const Observer = struct {
        fn run(_: *anyopaque, _: []const u8, tree: browser.ScriptTree) !void {
            tree.enableFormObservation();
            const form = tree.elementByTag("form", 0) orelse return error.ExpectedAuthoredElement;
            const child = tree.elementByTag("input", 0) orelse return error.ExpectedAuthoredElement;
            const unrelated = try byId(tree, "unrelated");
            var budget: usize = 4096;
            try expectOwner(tree, child, handle(form), &budget);
            try expectCount(tree, form, null, 1, &budget);
            try tree.remove(unrelated);
            try expectOwner(tree, child, handle(form), &budget);
            try tree.remove(form);
            try expectOwner(tree, child, null, &budget);
            try expectCount(tree, form, null, 0, &budget);
        }
    };
    var context: u8 = 0;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // Exact historical WPT malformed association pattern, with independent
    // authored observer appended. This test does not count the WPT original.
    _ = try browser.observeDocumentWithParserTree(arena.allocator(),
        "<!doctype html><div><form></div><input type=text></form><p id=unrelated></p><script>observe</script>",
        .{}, .{ .ctx = &context, .run = Observer.run });
}

test "live form first ID blockers and exhausted rebuilds do not publish partial membership" {
    const Observer = struct {
        fn run(_: *anyopaque, _: []const u8, tree: browser.ScriptTree) !void {
            const form = tree.elementByTag("form", 0) orelse return error.ExpectedAuthoredElement;
            const child = try byId(tree, "child");
            const blocker = try byId(tree, "f");
            var budget: usize = 4096;
            try std.testing.expectError(error.UnsupportedFormTreeScope, tree.readForm(child, .owner, &budget));
            tree.enableFormObservation();
            try expectOwner(tree, child, null, &budget);
            try expectCount(tree, form, null, 0, &budget);
            try tree.remove(blocker);
            var too_low: usize = 2;
            try std.testing.expectError(error.WorkLimit, tree.readForm(child, .owner, &too_low));
            try expectOwner(tree, child, handle(form), &budget);
            try expectCount(tree, form, null, 1, &budget);
            try tree.setAttribute(child, "form", "");
            try expectOwner(tree, child, null, &budget);
            try expectCount(tree, form, null, 0, &budget);
        }
    };
    var context: u8 = 0;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    _ = try browser.observeDocumentWithParserTree(arena.allocator(),
        "<!doctype html><div id=f></div><form id=f><input id=child form=f></form><script>observe</script>",
        .{}, .{ .ctx = &context, .run = Observer.run });
}
