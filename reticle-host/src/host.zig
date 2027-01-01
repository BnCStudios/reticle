//! What pages share.

const std = @import("std");
const fetch = @import("fetch");
const net = @import("net");
const storage = @import("storage");
const Gate = @import("gate.zig").Gate;

const AddressSpace = net.policy.AddressSpace;
const Certificates = std.crypto.Certificate.Bundle;

/// What pages and their servers learn of the user.
pub const Profile = enum {
    /// Cookies, storage and `Referer` as in Chrome.
    compat,
    /// Inside a page, other sites have no cookies and no storage. They are not told which page asks them,
    /// except by `Origin`. Each request has `Sec-GPC`, and `navigator` has `globalPrivacyControl`.
    privacy,
};

/// Gives some servers another user agent than the rest, and learns from answers which ones need it.
pub const Agents = struct {
    ctx: *anyopaque,
    /// For a document of `url` and all that it loads. The answer has to outlive the host.
    of: *const fn (ctx: *anyopaque, url: []const u8) []const u8,
    /// Whether a page is to be asked for once more from the start, as `of` has another answer now. Only
    /// asked about a `GET` for the page itself, and not about what comes the second time.
    isRefused: *const fn (ctx: *anyopaque, answer: *const Answer) anyerror!bool,

    pub const Answer = struct {
        url: []const u8,
        status: u16,
        /// Where a redirect leads to.
        location: ?[]const u8,
        content_type: ?[]const u8,
        body: []const u8,
    };
};

pub const Options = struct {
    profile: Profile = .compat,
    allow_jit: bool = false,
    user_agent: []const u8 = "Mozilla/5.0 (compatible; reticle/0.1)",
    accept_language: []const u8 = "en-US,en;q=0.9",
    /// Without it `user_agent` is for all.
    agents: ?Agents = null,
    /// `EngineOptions.is_automated`
    is_automated: bool = true,
    /// Requests of one page at a time, and those of them to one server.
    max_requests: usize = 16,
    max_requests_per_server: usize = 6,
    /// Of all pages together, to one server.
    max_requests_per_server_in_all: ?usize = null,
    /// Of one answer, after decompression.
    max_response_bytes: usize = 32 << 20,
    /// For one answer, without its redirects.
    request_timeout_ms: u32 = 30_000,
    private_addresses: enum {
        /// As the top of root.zig says.
        by_page,
        /// Pages may reach every address.
        always,
        /// Not even an address that was named.
        never,
    } = .by_page,
    /// Servers that count as if they were somewhere else than their address says, for tests.
    space_overrides: []const SpaceOverride = &.{},
    files: enum {
        /// Below the directory of the file that was named.
        own_directory,
        /// A file may read every other one.
        any,
        none,
    } = .own_directory,
    /// Trusted instead of those of the computer. The host has them once `init` has not failed, and frees
    /// them with its allocator.
    certificates: ?Certificates = null,
};

pub const SpaceOverride = struct {
    /// Such as `http://127.0.0.1:8080`.
    server: []const u8,
    space: AddressSpace,
};

/// It must not move while a page uses it.
pub const Host = struct {
    // The CLI chooses this once, before creating hosts or starting workers.
    var no_jit = std.atomic.Value(bool).init(false);

    pub fn disableJit() void {
        no_jit.store(true, .release);
    }

    pub fn resetJitForTest() void {
        if (!@import("builtin").is_test) @compileError("only tests can reset the process JIT policy");
        no_jit.store(false, .release);
    }

    pub fn jitAllowed(options: Options) bool {
        return options.allow_jit and options.profile != .privacy and !no_jit.load(.acquire);
    }

    gpa: std.mem.Allocator,
    io: std.Io,
    options: Options,
    /// Connections and certificates for the requests of all pages.
    network: fetch.Network,
    gate: Gate = .{},

    pub fn init(gpa: std.mem.Allocator, io: std.Io, options: Options) !Host {
        std.debug.assert(options.max_requests > 0 and options.max_requests_per_server > 0);
        std.debug.assert(options.max_response_bytes > 0);
        if (options.max_requests_per_server_in_all) |limit| std.debug.assert(limit > 0);
        const network: fetch.Network = if (options.certificates) |bundle| try .trusting(gpa, bundle) else .init(gpa);
        var effective = options;
        effective.allow_jit = jitAllowed(options);
        return .{ .gpa = gpa, .io = io, .options = effective, .network = network };
    }

    /// No page may be left.
    pub fn deinit(self: *Host) void {
        self.network.deinit(self.io);
        self.* = undefined;
    }

    /// What a request for the document at `url` says that the browser is.
    pub fn agentFor(self: *const Host, url: []const u8) []const u8 {
        return if (self.options.agents) |agents| agents.of(agents.ctx, url) else self.options.user_agent;
    }

    /// What each request says besides what it is for.
    pub fn profileHeaders(self: *const Host) []const fetch.Header {
        return switch (self.options.profile) {
            .compat => &.{},
            .privacy => &.{.{ .name = "Sec-GPC", .value = "1" }},
        };
    }

    /// Which addresses `server` may have for a request from `space`; null for an address that a person named.
    pub fn reach(self: *const Host, space: ?AddressSpace, server: []const u8) error{PrivateIpBlocked}!net.policy.Policy {
        if (self.overrideOf(server)) |there| {
            const is_refused = switch (self.options.private_addresses) {
                .always => false,
                .never => there != .public,
                .by_page => if (space) |from| from.farther(there) != there else false,
            };
            return if (is_refused) error.PrivateIpBlocked else .any;
        }
        return switch (self.options.private_addresses) {
            .always => .any,
            .never => .public_web,
            .by_page => if (space) |from| from.reach() else .any,
        };
    }

    pub fn overrideOf(self: *const Host, server: []const u8) ?AddressSpace {
        for (self.options.space_overrides) |override| if (std.mem.eql(u8, override.server, server)) return override.space;
        return null;
    }
};

/// Cookies and storage, for one page or several. It must not move or go while a page has it.
pub const Context = struct {
    cookies: storage.CookieJar,
    storage: storage.StorageManager,
    next_page: u64 = 1,

    pub fn init(gpa: std.mem.Allocator) Context {
        return .{ .cookies = .init(gpa, .{}), .storage = .init(gpa, .{}) };
    }

    pub fn deinit(self: *Context) void {
        self.cookies.deinit();
        self.storage.deinit();
        self.* = undefined;
    }
};
