const std = @import("std");
const turret = @import("turret");
const host_mod = @import("host");
const state_mod = @import("state.zig");
const nav = @import("tools_nav.zig");

const Call = turret.registry.Call;
const Place = state_mod.Place;

pub const Tabs = struct {
    pub const docs = .{
        .open = "Open a tab, go to an address if one is given, and make it the current tab",
        .list = "List the open tabs",
        .@"switch" = "Make another tab the current one, which all other tools use",
        .close = "Close a tab, or the current one",
    };

    const Listed = struct { tab: u32, url: []const u8, title: []const u8, current: bool };

    pub fn open(call: *Call, args: struct { url: ?[]const u8 = null, timeout_ms: u32 = state_mod.default_load_ms }) !Place {
        const st = state_mod.stateOf(call);
        if (st.tabs.items.len >= st.options.max_tabs) return call.raise(error.TooManyTabs, "{d} tabs are open; close one first", .{st.tabs.items.len});
        try st.tabs.ensureUnusedCapacity(st.gpa, 1);
        const before = st.current;
        const tab: state_mod.Tab = .{ .id = st.next_tab, .page = try host_mod.Page.create(st.host, &st.context, st.options.page) };
        st.next_tab += 1;
        st.tabs.appendAssumeCapacity(tab);
        st.current = tab.id;
        errdefer {
            st.close(tab.id);
            st.current = before;
        }
        const url = args.url orelse return state_mod.placeOf(call.arena, tab, true);
        return nav.goTo(call, tab, url, args.timeout_ms);
    }

    pub fn list(call: *Call) ![]const Listed {
        const st = state_mod.stateOf(call);
        const out = try call.arena.alloc(Listed, st.tabs.items.len);
        for (out, st.tabs.items) |*listed, tab| {
            const place = try state_mod.placeOf(call.arena, tab, true);
            listed.* = .{ .tab = tab.id, .url = place.url, .title = place.title, .current = tab.id == st.current };
        }
        return out;
    }

    pub fn @"switch"(call: *Call, args: struct { tab: u32 }) !Place {
        const tab = try find(call, args.tab);
        state_mod.stateOf(call).current = tab.id;
        return state_mod.placeOf(call.arena, tab, true);
    }

    pub fn close(call: *Call, args: struct { tab: ?u32 = null }) !void {
        const tab = if (args.tab) |id| try find(call, id) else try state_mod.currentTab(call);
        state_mod.stateOf(call).close(tab.id);
    }

    fn find(call: *Call, id: u32) !state_mod.Tab {
        return state_mod.stateOf(call).find(id) orelse call.raise(error.NoTab, "tab {d} is not open", .{id});
    }
};
