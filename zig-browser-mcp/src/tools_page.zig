const std = @import("std");
const turret = @import("turret");
const state_mod = @import("state.zig");
const actions = @import("actions.zig");
const engine_mod = @import("engine");

const Call = turret.registry.Call;
const Data = turret.data.Data;

const max_name = 100;
const max_value = 200;
const max_options = 20;

pub const Page = struct {
    pub const docs = .{
        .observe = "List the controls on the current page, for acting on them; `role` and `name` (a part of it) pick some",
        .act = "Click a control, type `text` into it, or press the key `text` on it, such as Enter or Control+A",
        .scroll = "Scroll by pixels, or to a control",
        .screenshot = "Take a picture of the visible part of the page; return `image` to see it",
    };

    const Control = struct {
        node: u32,
        role: []const u8,
        name: []const u8,
        value: ?[]const u8,
        checked: ?bool,
        focused: bool,
        /// Why the control cannot be used right now. One that is outside the viewport is scrolled to.
        blocked: ?[]const u8,
        /// The labels of a list to choose from.
        options: []const []const u8,
    };

    const Seen = struct {
        at: []const u8,
        url: []const u8,
        title: []const u8,
        controls: []const Control,
        /// How many more there are.
        more: u32,
    };

    pub fn observe(call: *Call, args: struct { role: ?[]const u8 = null, name: ?[]const u8 = null, max: u16 = 40 }) !Seen {
        const tab = try state_mod.currentTab(call);
        const engine = tab.engine();
        const json = try engine_mod.agent.observeJson(engine, call.arena);
        const seen = try turret.data.parseJson(call.arena, json);
        var controls: std.ArrayList(Control) = .empty;
        var more: u32 = 0;
        for (seen.get("controls").?.list) |item| {
            const role = item.get("role").?.string;
            const name = item.get("name").?.string;
            if (args.role) |wanted| if (!std.ascii.eqlIgnoreCase(wanted, role)) continue;
            if (args.name) |wanted| if (std.ascii.findIgnoreCase(name, wanted) == null) continue;
            if (controls.items.len >= args.max) {
                more += 1;
                continue;
            }
            const node = std.math.cast(u32, item.get("nodeId").?.int) orelse continue;
            try controls.append(call.arena, .{
                .node = node,
                .role = role,
                .name = state_mod.clip(name, max_name),
                .value = if (item.get("value")) |value| state_mod.clip(value.string, max_value) else null,
                .checked = if (item.get("checked")) |checked| checked.bool else null,
                .focused = item.get("focused").?.bool,
                .blocked = if (item.get("blocked")) |reason| reason.string else null,
                .options = try optionsOf(call.arena, engine, node),
            });
        }
        const place = try state_mod.placeOf(call.arena, tab, true);
        return .{
            .at = try std.fmt.allocPrint(call.arena, "{f}", .{try state_mod.At.of(tab)}),
            .url = place.url,
            .title = place.title,
            .controls = controls.items,
            .more = more,
        };
    }

    fn optionsOf(arena: std.mem.Allocator, engine: *engine_mod.BrowserEngine, node: u32) ![]const []const u8 {
        const doc = engine.dom();
        const n = doc.get(node) orelse return &.{};
        if (!std.mem.eql(u8, n.tag, "select")) return &.{};
        var out: std.ArrayList([]const u8) = .empty;
        var child = n.first_child;
        while (doc.get(child)) |option| : (child = option.next_sibling) {
            if (option.kind != .element or !std.mem.eql(u8, option.tag, "option")) continue;
            if (out.items.len >= max_options) break;
            const label = try doc.getTextContent(arena, child);
            try out.append(arena, state_mod.clip(std.mem.trim(u8, label, " \t\r\n"), max_name));
        }
        return out.items;
    }

    const ActArgs = struct {
        at: []const u8,
        node: u32,
        action: enum { click, type, press } = .click,
        text: ?[]const u8 = null,
        timeout_ms: u32 = state_mod.default_settle_ms,
    };

    pub fn act(call: *Call, args: ActArgs) !actions.Done {
        const action: engine_mod.agent.Action = switch (args.action) {
            .click => .click,
            .type => .{ .type_text = args.text orelse return call.raise(error.InvalidArguments, "`type` needs a `text`", .{}) },
            .press => .{ .press = engine_mod.input.keyDownFor(args.text orelse return call.raise(error.InvalidArguments, "`press` needs the key as `text`", .{})) orelse
                return call.raise(error.InvalidArguments, "this is not a key; keys are named like Enter, ArrowDown, a or Control+A", .{}) },
        };
        const tab = try actions.fresh(call, args.at);
        const outcome = try actions.perform(call, tab, args.node, action);
        return actions.finish(call, tab, outcome, args.timeout_ms);
    }

    const Scrolled = struct { x: f64, y: f64 };

    pub fn scroll(call: *Call, args: struct { x: f64 = 0, y: f64 = 0, at: ?[]const u8 = null, node: ?u32 = null }) !Scrolled {
        const tab = if (args.at) |at| try actions.fresh(call, at) else try state_mod.currentTab(call);
        const engine = tab.engine();
        if (args.node) |node| {
            if (args.at == null) return call.raise(error.InvalidArguments, "`node` needs the `at` of its observation", .{});
            if (!engine.dom().isConnected(node)) return call.raise(error.UnknownControl, "this node is not on the page", .{});
            try engine.scrollToElement(node);
        }
        // Larger steps say nothing more, and the engine counts in 32 bits.
        const limit = 1e7;
        _ = try engine.scroll(@floatCast(std.math.clamp(args.x, -limit, limit)), @floatCast(std.math.clamp(args.y, -limit, limit)));
        try engine.fireTextEvents();
        return .{ .x = engine.state.scroll_x, .y = engine.state.scroll_y };
    }

    const Picture = struct { image: []const u8, width: u32, height: u32 };

    pub fn screenshot(call: *Call) !Picture {
        const tab = try state_mod.currentTab(call);
        const png = try tab.engine().renderPng(call.arena);
        const options = &tab.engine().state.options;
        return .{ .image = try call.attach("image/png", png), .width = options.viewport_width, .height = options.viewport_height };
    }
};
