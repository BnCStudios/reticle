const std = @import("std");
const turret = @import("turret");
const state_mod = @import("state.zig");
const visible_text = @import("visible_text.zig");

const Call = turret.registry.Call;
const Data = turret.data.Data;

const default_max = 4_000;

pub const Read = struct {
    pub const docs = .{
        .text = "Read the visible text of the page, or of the first element that a CSS selector finds",
        .markdown = "Read the page as Markdown",
        .html = "Read the HTML of the page as it is now, or of one element",
        .evaluate = "Run JavaScript in the page; its value has to be JSON, and `exception` says what went wrong",
    };

    /// A part of a long text. `next` is the `offset` of the rest, or null.
    const Part = struct { text: []const u8, length: u64, next: ?u64 };
    const Args = struct { selector: ?[]const u8 = null, offset: u64 = 0, max: u32 = default_max };

    pub fn text(call: *Call, args: Args) !Part {
        const tab = try state_mod.currentTab(call);
        const node = try find(call, tab, args.selector);
        return part(try visible_text.of(call.arena, tab.engine(), node), args.offset, args.max);
    }

    pub fn html(call: *Call, args: Args) !Part {
        const tab = try state_mod.currentTab(call);
        const node = try find(call, tab, args.selector);
        const answer = try ask(call, tab, "DOM.getOuterHTML", .{ .nodeId = tab.engine().state.devtools.numberOf(node) });
        const result = answer.get("result") orelse return call.fail("the browser could not write this element out", .{});
        return part(result.get("outerHTML").?.string, args.offset, args.max);
    }

    pub fn markdown(call: *Call, args: struct { offset: u64 = 0, max: u32 = default_max }) !Part {
        const tab = try state_mod.currentTab(call);
        const convert = state_mod.stateOf(call).options.markdown orelse return call.raise(error.Unsupported, "this browser has no Markdown; use read.text", .{});
        return part(try convert(call.arena, tab.engine()), args.offset, args.max);
    }

    const Value = struct { value: Data, exception: ?[]const u8 };

    pub fn evaluate(call: *Call, args: struct { script: []const u8, max: u32 = default_max }) !Value {
        const tab = try state_mod.currentTab(call);
        const time = try state_mod.timeFor(call, state_mod.default_settle_ms);
        const answer = answer: {
            tab.page.limitScripts(time);
            defer tab.page.script_end = .none;
            break :answer try ask(call, tab, "Runtime.evaluate", .{ .expression = args.script, .returnByValue = true });
        };
        const result = answer.get("result") orelse return call.fail("the browser could not run this script; it may be too long, or take too long", .{});
        const exception: ?[]const u8 = if (result.get("exceptionDetails")) |details| try describe(call, details) else null;
        const value = result.get("result").?.get("value") orelse .null;

        var counter: std.Io.Writer.Discarding = .init(&.{});
        turret.data.writeJson(value, &counter.writer) catch return call.fail("the value is nested too deeply", .{});
        const size = counter.fullCount();
        if (size > args.max) return call.raise(error.TooLarge, "the value has {d} bytes of JSON, and `max` is {d}; return less, or raise `max`", .{ size, args.max });
        // The script may have asked for another page. Without a quiet time, a page at rest costs none.
        _ = tab.page.settle(.{ .timeout_ms = time, .quiet_ms = 0 }) catch |err| return state_mod.loadFailed(call, err);
        return .{ .value = value, .exception = exception };
    }

    /// What was thrown and, for an error, its name and message.
    fn describe(call: *Call, details: Data) ![]const u8 {
        const summary = details.get("text").?.string;
        const thrown = details.get("exception") orelse return summary;
        const what = thrown.get("description") orelse thrown.get("value") orelse return summary;
        if (what != .string) return summary;
        return state_mod.clip(try std.fmt.allocPrint(call.arena, "{s} {s}", .{ summary, what.string }), 500);
    }

    fn find(call: *Call, tab: state_mod.Tab, selector: ?[]const u8) !u32 {
        const doc = tab.engine().dom();
        const wanted = selector orelse return doc.root;
        const found = doc.querySelector(call.arena, wanted) catch |err| {
            if (err == error.OutOfMemory) return err;
            return call.raise(error.InvalidSelector, "this is not a CSS selector that the browser knows", .{});
        };
        return found orelse call.raise(error.NotFound, "no element matches the selector", .{});
    }

    fn ask(call: *Call, tab: state_mod.Tab, method: []const u8, params: anytype) !Data {
        var message: std.Io.Writer.Allocating = .init(call.arena);
        try std.json.Stringify.value(.{ .id = 1, .method = method, .params = params }, .{}, &message.writer);
        const reply = try tab.engine().devtoolsDispatch(call.arena, message.written());
        return turret.data.parseJson(call.arena, try call.secrets.cleanText(call.arena, reply));
    }

    fn part(all: []const u8, offset: u64, max: u32) Part {
        const from = state_mod.charStart(all, std.math.lossyCast(usize, offset));
        const shown = state_mod.clip(all[from..], max);
        const end = from + shown.len;
        return .{ .text = shown, .length = all.len, .next = if (end < all.len) end else null };
    }
};
