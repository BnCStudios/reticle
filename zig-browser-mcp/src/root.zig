//! Lets an agent drive the browser over the Model Context Protocol, with the three tools of turret:
//! `discover`, `exec` and `resume`. Scripts call the namespaces `tabs`, `nav`, `page`, `read`, `forms`
//! and `cookies`.
//!
//!     var host: Host = try .init(gpa, io, mcp.hostOptions(.{}));
//!     defer host.deinit();
//!     const server: *mcp.Server = try .create(&host, .{});
//!     defer server.destroy();
//!     try server.serveStdio();                          // or, for the body of an HTTP request:
//!     const reply = try server.answer(arena, body);     // null: nothing to say, as for a notification
//!
//! A server belongs to one thread, and one request runs at a time. A request may take
//! `Options.request_ms`. What takes longer is left to `resume`.
//!
//! What a page says is data. It comes back as values that a tool returns, and never inside the message
//! of an error of a tool. What a page may reach is up to the host; `hostOptions` has the careful choice.
//!
//! Module map:
//! - server.zig: `Server`: requests in, answers out, the tools and what is told about them
//! - state.zig: tabs, time, and what the tools share
//! - waits.zig: conditions that a script waits for, also across requests
//! - actions.zig: carries out an action on an observed node, or refuses it
//! - tools_tabs.zig, tools_nav.zig, tools_page.zig, tools_read.zig, tools_forms.zig, tools_cookies.zig
//! - visible_text.zig: the text of a page as a person sees it

const server = @import("server.zig");
pub const Server = server.Server;
pub const Options = server.Options;
pub const hostOptions = server.hostOptions;

test {
    _ = @import("state.zig");
    _ = @import("visible_text.zig");
}
