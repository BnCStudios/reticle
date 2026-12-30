//! The browser as a program: what the command `reticle` does.
//!
//! - command.zig, main.zig: the commands and their flags; reading.zig, markdown*.zig: pages as output
//! - crawl*.zig: many pages, with the links between them
//! - agents.zig: the Model Context Protocol under `serve`; `mcp` has it on standard input and output
//! - agent_setup.zig: the settings with which other programs start `mcp`
//! - server.zig, http.zig, access.zig, websocket.zig, client.zig: `serve`: connections of DevTools clients
//! - browser*.zig, worker.zig, turns.zig, served_page.zig, interception.zig, dialogs.zig,
//!   download_news.zig: contexts, targets, pages and sessions, scripts that wait for clients, files for the disk
//! - heap.zig: memory that goes from thread to thread
//! - message.zig, filter.zig, inbox.zig: messages, and how the threads hand each other work
//!
//! A message goes from the thread of its connection to that of the browser, and if it is for a page on to
//! that of the worker. Answers and events go straight into the queue of the client.

pub const markdown = @import("markdown.zig").of;
pub const Server = @import("server.zig").Server;
pub const Options = @import("server.zig").Options;
pub const Heap = @import("heap.zig").Heap;

test {
    _ = @import("access.zig");
    _ = @import("agent_setup.zig");
    _ = @import("client.zig");
    _ = @import("crawl_names.zig");
    _ = @import("crawl_robots.zig");
    _ = @import("command.zig");
    _ = @import("filter.zig");
    _ = @import("heap.zig");
    _ = @import("markdown_text.zig");
    _ = @import("message.zig");
    _ = @import("served_page.zig");
    _ = @import("turns.zig");
    _ = @import("websocket.zig");
}
