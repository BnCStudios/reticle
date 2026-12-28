//! The browser as a program: what the command `zig-browser` does.
//!
//! - command.zig: the commands and their flags; main.zig: runs them
//! - reading.zig: `html`, `markdown` and `screenshot`
//! - markdown.zig, markdown_table.zig, markdown_text.zig: a page as Markdown
//! - agents.zig: the Model Context Protocol under `serve`; `mcp` has it on standard input and output
//!
//! `serve` is a server for clients of the DevTools protocol, such as Puppeteer and Playwright:
//!
//! - server.zig: connections, and the threads that read and write them
//! - http.zig: `/json/version` and the way to a WebSocket; access.zig: who may use it
//! - websocket.zig: messages over a connection
//! - client.zig: the queue of a client, with its limits
//! - browser.zig: contexts, targets and sessions, on one thread; browser_methods.zig: `Browser.*` and `Target.*`
//! - worker.zig: the pages of a browser context, on a thread of their own
//! - interception.zig: a session that decides about the requests of a page
//! - served_page.zig: a page and its sessions; history.zig, cookies.zig: methods that need more than the engine
//! - message.zig: the messages of the protocol; filter.zig: kinds of target
//! - inbox.zig: how the threads hand each other work
//!
//! A message goes from the thread of its connection to that of the browser, and if it is for a page on to
//! that of the worker. Answers and events go straight into the queue of the client.

pub const markdown = @import("markdown.zig").of;
pub const Server = @import("server.zig").Server;
pub const Options = @import("server.zig").Options;

test {
    _ = @import("access.zig");
    _ = @import("client.zig");
    _ = @import("command.zig");
    _ = @import("filter.zig");
    _ = @import("markdown_text.zig");
    _ = @import("message.zig");
    _ = @import("served_page.zig");
    _ = @import("websocket.zig");
}
