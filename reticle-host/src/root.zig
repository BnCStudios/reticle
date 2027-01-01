//! What a program needs around the engine when it has no window: pages from the network and from files,
//! everything that they load, and the time that they need. `Page` shows the use.
//!
//! A page and its context belong to one thread. Only the requests run beside it, and touch neither. So
//! the allocator has to be safe for several threads, and `io` has to have concurrency.
//!
//! Which server a page may reach: what a person named (`goto`), and from there on only what is no nearer
//! than the server that the page came from (`net.policy.AddressSpace`). A public page reaches no private
//! address, whatever its name resolves to. A file reads only below the directory of the file that was named.
//!
//! page_files.zig and fetches.zig answer the engine, documents.zig gets documents, traffic.zig sends,
//! downloads.zig keeps what goes to the disk. plain_files.zig gets what no page asks for, and gate.zig counts
//! what a server has to do.

pub const Host = @import("host.zig").Host;
pub const Options = @import("host.zig").Options;
pub const Agents = @import("host.zig").Agents;
pub const Profile = @import("host.zig").Profile;
pub const SpaceOverride = @import("host.zig").SpaceOverride;
pub const Context = @import("host.zig").Context;
/// One page, on one thread:
///
///     var host: Host = try .init(gpa, io, .{});
///     defer host.deinit();
///     var context: Context = .init(gpa);              // cookies and storage; pages can share it
///     defer context.deinit();
///     const page: *Page = try .create(&host, &context, .{});
///     defer page.destroy();
///     _ = try page.goto("https://example.org/", .{});  // `addressOf` makes one out of what a person typed
///     // page.engine is a `BrowserEngine`: read it, click, type, render. After something that may have
///     // started a request or a navigation:
///     _ = try page.settle(.{});
///
/// A thread with several pages, or with something else to wait for, uses `page.start` and `page.step`
/// instead of `goto` and `settle`.
pub const Page = @import("page.zig").Page;
pub const addressOf = @import("address.zig").addressOf;
pub const getFile = @import("plain_files.zig").get;

const downloads = @import("downloads.zig");
const page = @import("page.zig");
pub const PageOptions = page.PageOptions;
pub const GotoOptions = page.GotoOptions;
pub const SettleOptions = page.SettleOptions;
pub const Settled = page.Settled;
pub const Visit = page.Visit;
pub const ClientWait = page.ClientWait;
pub const Downloads = downloads.Downloads;
pub const DownloadBehavior = downloads.Behavior;
pub const DownloadId = downloads.Id;
pub const DownloadEvent = downloads.Event;
pub const DownloadListener = downloads.Listener;
pub const Wake = @import("traffic.zig").Wake;
pub const AddressSpace = @import("net").policy.AddressSpace;

test {
    _ = @import("content.zig");
    _ = @import("download_names.zig");
    _ = @import("gate.zig");
    _ = @import("headers.zig");
    _ = @import("intercept.zig");
    _ = @import("local_files.zig");
    _ = @import("net_errors.zig");
    _ = @import("origins.zig");
}
