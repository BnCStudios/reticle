//! Lets an agent drive the browser over the Model Context Protocol, with the three tools of turret:
//! `discover`, `exec` and `resume`. Scripts call the namespaces `tabs`, `nav`, `page`, `read`, `forms`
//! and `cookies`, each in its tools_*.zig. `Server` shows how to embed it.
//!
//! What a page says is data. It comes back as values that a tool returns, and never inside the message
//! of an error of a tool. What a page may reach is up to the host; `hostOptions` has the careful choice.
//!
//! server.zig takes requests, state.zig holds tabs and time, waits.zig has the conditions that a script
//! waits for, actions.zig acts on an observed node, visible_text.zig reads a page as a person sees it,
//! policy.zig refuses what a script may not do.

const server = @import("server.zig");
///     var host: Host = try .init(gpa, io, mcp.hostOptions(.{}));
///     defer host.deinit();
///     const server: *mcp.Server = try .create(&host, .{});
///     defer server.destroy();
///     try server.serveStdio();                          // or, for the body of an HTTP request:
///     const reply = try server.answer(arena, body);     // null: nothing to say, as for a notification
///
/// A server belongs to one thread, and one request runs at a time. A request may take
/// `Options.request_ms`. What takes longer is left to `resume`.
pub const Server = server.Server;
pub const Options = server.Options;
/// Which tools scripts may call, how often, and how much. It is in `Options.limits`.
pub const Limits = @import("policy.zig").Limits;
pub const checkLimits = server.checkLimits;
pub const hostOptions = server.hostOptions;

test {
    _ = @import("policy.zig");
    _ = @import("state.zig");
    _ = @import("visible_text.zig");
}
