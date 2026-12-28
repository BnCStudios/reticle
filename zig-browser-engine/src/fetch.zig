const fetch_fn_mod = @import("fetch/fetch_fn.zig");
const hosted_mod = @import("fetch/hosted.zig");
const host_mod = @import("fetch/host.zig");
const state_mod = @import("fetch/state.zig");

pub const FetchHeader = state_mod.FetchHeader;
pub const OwnedHeader = state_mod.OwnedHeader;
pub const FetchRouteSpec = state_mod.FetchRouteSpec;
pub const FetchOutcome = state_mod.FetchOutcome;
pub const FetchLogEntry = state_mod.FetchLogEntry;
pub const FetchState = state_mod.FetchState;
pub const FetchHost = host_mod.FetchHost;
pub const FetchRequest = hosted_mod.Request;
pub const FetchAnswer = hosted_mod.Answer;
pub const Fetcher = hosted_mod.Fetcher;
pub const finish = hosted_mod.finish;
pub const failWith = hosted_mod.failWith;
pub const cancelAll = hosted_mod.cancelAll;
pub const processNext = fetch_fn_mod.processNext;

const families = .{
    @import("fetch/headers.zig"),
    @import("fetch/abort.zig"),
    @import("fetch/form_data.zig"),
    @import("fetch/request.zig"),
    @import("fetch/response.zig"),
    @import("fetch/fetch_fn.zig"),
};

/// Installs `Headers`, `Request`, `Response`, `AbortController`, `AbortSignal`,
/// `FormData`, and `fetch` onto the JS VM global environment.
pub fn installApis(host: *FetchHost) !void {
    inline for (families) |family| try family.install(host);
}
