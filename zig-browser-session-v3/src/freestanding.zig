const session = @import("session.zig");

var state: session.Session = .{};

pub export fn browser_session_init() void {
    state.init();
}

pub export fn browser_session_open_home() u32 {
    return state.open(.home) catch 0;
}

pub export fn browser_session_goto_library(tab_id: u32) u32 {
    state.navigate(tab_id, .library) catch return 1;
    return 0;
}

pub export fn browser_session_back(tab_id: u32) u32 {
    state.travel(tab_id, .back) catch return 1;
    return 0;
}

pub export fn browser_session_close(tab_id: u32) u32 {
    state.close(tab_id) catch return 1;
    return 0;
}
