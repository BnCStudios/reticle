//! What a program needs around the engine when it has no window: pages from the network and from files,
//! everything that they load, and the time that they need.
//!
//!     var host: Host = try .init(gpa, io, .{});
//!     defer host.deinit();
//!     var context: Context = .init(gpa);              // cookies and storage; pages can share it
//!     defer context.deinit();
//!     const page: *Page = try .create(&host, &context, .{});
//!     defer page.destroy();
//!     _ = try page.goto("https://example.org/", .{});  // `addressOf` makes one out of what a person typed
//!     // page.engine is a `BrowserEngine`: read it, click, type, render. After something that may have
//!     // started a request or a navigation:
//!     _ = try page.settle(.{});
//!
//! A thread with several pages, or with something else to wait for, uses `page.start` and `page.step`
//! instead of `goto` and `settle`.
//!
//! A page and its context belong to one thread. Only the requests run beside it, and touch neither. So
//! the allocator has to be safe for several threads, and `io` has to have concurrency.
//!
//! Which server a page may reach: what a person named (`goto`), and from there on only what is no nearer
//! than the server that the page came from (`net.policy.AddressSpace`). A public page reaches no private
//! address, whatever its name resolves to. A file reads only below the directory of the file that was named.
//!
//! Module map:
//! - host.zig: `Host`, `Options`, `Context`: what pages share
//! - page.zig: `Page`: going to an address, and letting time pass until nothing is left to do
//! - net_errors.zig: how DevTools clients know the reasons why a document does not come
//! - documents.zig: getting a document, with its redirects
//! - page_files.zig: answering the engine's `Loader`
//! - fetches.zig: answering the engine's `Fetcher`
//! - origins.zig: what is known about where documents came from
//! - traffic.zig: requests side by side, each one step without redirects
//! - intercept.zig: requests that a client of DevTools holds and changes, and what it adds to all
//! - headers.zig: what the requests of a page say: Referer, Accept, cookies
//! - local_files.zig: `file:` addresses, and which of them a page may read
//! - content.zig: what kind of document an answer is, as HTML
//! - charset.zig: bytes to UTF-8
//! - address.zig: `addressOf`

pub const Host = @import("host.zig").Host;
pub const Options = @import("host.zig").Options;
pub const SpaceOverride = @import("host.zig").SpaceOverride;
pub const Context = @import("host.zig").Context;
pub const Page = @import("page.zig").Page;
pub const addressOf = @import("address.zig").addressOf;

const page = @import("page.zig");
pub const PageOptions = page.PageOptions;
pub const GotoOptions = page.GotoOptions;
pub const SettleOptions = page.SettleOptions;
pub const Settled = page.Settled;
pub const Visit = page.Visit;
pub const ClientWait = page.ClientWait;
pub const Wake = @import("traffic.zig").Wake;

test {
    _ = @import("charset.zig");
    _ = @import("content.zig");
    _ = @import("headers.zig");
    _ = @import("intercept.zig");
    _ = @import("local_files.zig");
    _ = @import("net_errors.zig");
}
