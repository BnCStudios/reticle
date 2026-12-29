const std = @import("std");
const turret = @import("turret");
const state_mod = @import("state.zig");
const waits = @import("waits.zig");

const Call = turret.registry.Call;
const Place = state_mod.Place;

pub const Nav = struct {
    pub const docs = .{
        .goto = "Go to an address in the current tab",
        .back = "Go one page back",
        .forward = "Go one page forward",
        .reload = "Load the page again",
        .wait = "Wait until a text, an element or a part of the address is there (or gone), or without these until the page is settled",
    };

    const Time = struct { timeout_ms: u32 = state_mod.default_load_ms };

    pub fn goto(call: *Call, args: struct { url: []const u8, timeout_ms: u32 = state_mod.default_load_ms }) !Place {
        return goTo(call, try state_mod.currentTab(call), args.url, args.timeout_ms);
    }

    pub fn back(call: *Call, args: Time) !Place {
        return travel(call, -1, args.timeout_ms);
    }

    pub fn forward(call: *Call, args: Time) !Place {
        return travel(call, 1, args.timeout_ms);
    }

    pub fn reload(call: *Call, args: Time) !Place {
        const tab = try state_mod.currentTab(call);
        const visit = tab.page.reload(.{ .timeout_ms = try state_mod.timeFor(call, args.timeout_ms) }) catch |err| return state_mod.loadFailed(call, err);
        return arrived(call, tab, visit.end == .settled);
    }

    const WaitArgs = struct {
        text: ?[]const u8 = null,
        selector: ?[]const u8 = null,
        url: ?[]const u8 = null,
        gone: bool = false,
        timeout_ms: u32 = state_mod.default_load_ms,
    };

    pub fn wait(call: *Call, args: WaitArgs) !turret.registry.Outcome(Place) {
        const st = state_mod.stateOf(call);
        const tab = try state_mod.currentTab(call);
        if (args.selector) |selector| _ = tab.engine().dom().querySelector(call.arena, selector) catch |err| {
            if (err == error.OutOfMemory) return err;
            return call.raise(error.InvalidSelector, "this is not a CSS selector that the browser knows", .{});
        };
        if (args.gone and args.text == null and args.selector == null) return call.raise(error.InvalidArguments, "`gone` needs a `text` or a `selector`", .{});
        const wanted: waits.Wait = .{
            .id = 0,
            .tab = tab.id,
            .end_ms = st.nowMs() +| args.timeout_ms,
            .condition = .{ .text = args.text, .selector = args.selector, .url = args.url, .gone = args.gone },
        };
        return switch (try waits.run(st, call.arena, wanted)) {
            .place => |place| .{ .value = place },
            .pending => .{ .@"suspend" = try st.waits.keep(st.gpa, call.arena, wanted) },
            .failed => |failure| if (std.mem.eql(u8, failure.code, "Timeout"))
                call.raise(error.Timeout, "{s}", .{failure.message})
            else
                call.fail("{s}: {s}", .{ failure.code, failure.message }),
        };
    }
};

pub fn goTo(call: *Call, tab: state_mod.Tab, url: []const u8, timeout_ms: u32) !Place {
    const time = try state_mod.timeFor(call, timeout_ms);
    const visit = tab.page.goto(url, .{ .timeout_ms = time }) catch |err| return state_mod.loadFailed(call, err);
    return arrived(call, tab, visit.end == .settled);
}

fn travel(call: *Call, step: i32, timeout_ms: u32) !Place {
    const tab = try state_mod.currentTab(call);
    const time = try state_mod.timeFor(call, timeout_ms);
    const moved = tab.engine().go(step) catch |err| return state_mod.loadFailed(call, err);
    if (!moved) return call.raise(error.NoHistory, "there is no page in that direction", .{});
    const end = tab.page.settle(.{ .timeout_ms = time }) catch |err| return state_mod.loadFailed(call, err);
    return arrived(call, tab, end == .settled);
}

/// The page may have sent the user on to an address that does not load.
fn arrived(call: *Call, tab: state_mod.Tab, settled: bool) !Place {
    if (tab.page.navigation_error) |err| return state_mod.loadFailed(call, err);
    return state_mod.placeOf(call.arena, tab, settled);
}
