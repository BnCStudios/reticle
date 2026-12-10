const std = @import("std");
const browser = @import("browser_tree");

const Action = union(enum) {
    expect_missing_id: []const u8,
    expect_missing_document_element,
    set_by_id: struct { key: []const u8, attr: []const u8, value: []const u8 },
    set_by_tag: struct { tag: []const u8, index: usize, attr: []const u8, value: []const u8 },
    expect_attr_by_id: struct { key: []const u8, attr: []const u8, value: []const u8 },
    remove_by_id: []const u8,
    set_removed: struct { attr: []const u8, value: []const u8 },
    remove_root,
    save_tag: struct { tag: []const u8, index: usize },
    append_saved_at_root,
    fail,
};
const Payload = struct { source: []const u8, steps: [][]const Action };
const Scenario = struct {
    steps: [][]const Action,
    next: usize = 0,
    saved: ?browser.ScriptNode = null,
    removed: ?browser.ScriptNode = null,

    fn execute(raw: *anyopaque, _: []const u8, dom: browser.ScriptTree) !void {
        const self: *Scenario = @ptrCast(@alignCast(raw));
        if (self.next >= self.steps.len) return error.UnexpectedScript;
        const actions = self.steps[self.next];
        self.next += 1;
        for (actions) |action| switch (action) {
            .expect_missing_id => |key| if (dom.getElementById(key) != null) return error.UnexpectedElement,
            .expect_missing_document_element => if (dom.documentElement() != null) return error.UnexpectedElement,
            .set_by_id => |a| try dom.setAttribute(dom.getElementById(a.key) orelse return error.ExpectedElement, a.attr, a.value),
            .set_by_tag => |a| try dom.setAttribute(dom.elementByTag(a.tag, a.index) orelse return error.ExpectedElement, a.attr, a.value),
            .expect_attr_by_id => |a| {
                const id = dom.getElementById(a.key) orelse return error.ExpectedElement;
                const value = (try dom.getAttribute(id, a.attr)) orelse return error.AttributeNotFound;
                if (!std.mem.eql(u8, value, a.value)) return error.UnexpectedAttribute;
            },
            .remove_by_id => |key| {
                self.removed = dom.getElementById(key) orelse return error.ExpectedElement;
                try dom.remove(self.removed.?);
            },
            .set_removed => |a| try dom.setAttribute(self.removed orelse return error.ExpectedElement, a.attr, a.value),
            .remove_root => try dom.remove(dom.documentElement() orelse return error.ExpectedElement),
            .save_tag => |a| self.saved = dom.elementByTag(a.tag, a.index) orelse return error.ExpectedElement,
            .append_saved_at_root => try dom.appendDocumentElement(self.saved orelse return error.ExpectedElement),
            .fail => return error.SyntheticHostFailure,
        };
    }
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var buf: [4096]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &buf);
    const input = try reader.interface.allocRemaining(a, .limited(64 * 1024));
    const request = try std.json.parseFromSlice(Payload, a, input, .{});
    var scenario: Scenario = .{ .steps = request.value.steps };
    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &out_buf);
    if (browser.observeDocumentWithParserTree(a, request.value.source, .{ .nodes = 4096 }, .{ .ctx = &scenario, .run = Scenario.execute })) |observed| {
        if (scenario.next != scenario.steps.len) return error.MissingScript;
        try std.json.Stringify.value(.{ .observation = observed }, .{}, &stdout.interface);
    } else |err| {
        try std.json.Stringify.value(.{ .parse_error = @errorName(err) }, .{}, &stdout.interface);
    }
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
}
