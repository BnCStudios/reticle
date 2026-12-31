const std = @import("std");
const devtools_mod = @import("devtools");
const dom_runtime_mod = @import("dom_runtime");
const awaited_mod = @import("devtools/awaited.zig");
const dispatch_mod = @import("devtools/dispatch.zig");
const dom_mod = @import("devtools/dom.zig");
const emulation_mod = @import("devtools/emulation.zig");
const intercept_mod = @import("devtools/intercept.zig");
const known_nodes_mod = @import("devtools/known_nodes.zig");
const lifecycle_mod = @import("devtools/lifecycle.zig");
const navigation_mod = @import("devtools/navigation.zig");
const new_document_mod = @import("devtools/new_document.zig");
const notes_mod = @import("devtools/notes.zig");
const network_conditions = @import("devtools/network_conditions.zig");
const overrides_mod = @import("devtools/overrides.zig");
const remote_objects_mod = @import("devtools/remote_objects.zig");
const bindings_mod = @import("devtools/bindings.zig");
const bodies_mod = @import("devtools/bodies.zig");
const search_mod = @import("devtools/search.zig");
const security_mod = @import("security.zig");
const trace_mod = @import("devtools/trace.zig");

const json_rpc = devtools_mod.json_rpc;
const NodeId = dom_runtime_mod.NodeId;

pub const TraceLog = trace_mod.TraceLog;
pub const NetworkHeader = notes_mod.NetworkHeader;
pub const Place = notes_mod.Place;
pub const Redirect = notes_mod.Redirect;
pub const Sent = notes_mod.Sent;
pub const intercept = intercept_mod;
pub const isHeader = overrides_mod.isHeader;
pub const document_request = notes_mod.document_request;
pub const dispatchCdp = dispatch_mod.dispatchCdp;
pub const methods = dispatch_mod.methods;
pub const awaited = awaited_mod;
pub const known_nodes = known_nodes_mod;
pub const NetworkConditions = network_conditions.Conditions;
pub const Next = json_rpc.EventQueue.Next;
pub const findLayoutNodeForDom = dom_mod.findLayoutNodeForDom;

pub const DevToolsBridge = struct {
    allocator: std.mem.Allocator,
    events: json_rpc.EventQueue,
    trace: TraceLog,
    completed_trace: ?TraceLog = null,
    max_message_bytes: usize,
    /// The server around a page may name its target like this, and has to keep the text.
    frame_id: []const u8 = "main-frame",
    /// The client that is asking. The server around a page numbers its clients, if there are more.
    client: u64 = 0,
    known_nodes: known_nodes_mod.KnownNodes = .{},
    /// What clients call the first node of the document. A new document goes on after the last one, as in
    /// Chrome: a client can still look up a number among the nodes of the document before, and has to find
    /// none there. 0 is no node.
    first_node: u64 = 1,
    loader_seq: u64 = 1,
    /// The page waits for its first document, which has been decided.
    is_unstarted: bool = false,
    /// Of the document that a host is getting, once clients know of its request.
    loader_next: ?u64 = null,
    loader_last: u64 = 1,
    /// The execution context of the page.
    /// The number of the latest execution context.
    last_context: u64 = 0,
    /// Of the isolated worlds that clients named, each of which has its place here and one more as its number.
    world_names: std.ArrayList([]u8) = .empty,
    lifecycle: lifecycle_mod.Lifecycle = .{},
    new_document_scripts: new_document_mod.Scripts = .{},
    replaced: emulation_mod.Replaced = .{},
    page_enabled: bool = false,
    runtime_enabled: bool = false,
    security_enabled: bool = false,
    network_enabled: bool = false,
    tracing_active: bool = false,
    next_request_id: u64 = 1,
    ssrf_blocks: u64 = 0,
    csp_blocks: u64 = 0,
    remote_objects: remote_objects_mod.RemoteObjects = .{},
    searches: search_mod.Searches = .{},
    bindings: bindings_mod.Bindings = .{},
    exception_count: u64 = 0,
    awaited: awaited_mod.List = .empty,
    navigation: navigation_mod.Navigation = .{},
    interception: intercept_mod.Interception = .{},
    overrides: overrides_mod.Overrides = .{},
    bodies: bodies_mod.Bodies = .{},
    /// How the document came that is being loaded.
    response: security_mod.ResponseHeaders = .{},

    pub fn init(
        allocator: std.mem.Allocator,
        max_events: usize,
        max_trace_entries: usize,
        max_trace_detail_bytes: usize,
        max_message_bytes: usize,
    ) DevToolsBridge {
        return .{
            .allocator = allocator,
            .events = json_rpc.EventQueue.init(allocator, max_events),
            .trace = TraceLog.init(allocator, max_trace_entries, max_trace_detail_bytes),
            .max_message_bytes = max_message_bytes,
        };
    }

    pub fn deinit(self: *DevToolsBridge) void {
        self.events.deinit();
        self.trace.deinit();
        for (self.world_names.items) |name| self.allocator.free(name);
        self.world_names.deinit(self.allocator);
        self.new_document_scripts.deinit(self.allocator);
        self.remote_objects.deinit(self.allocator);
        self.searches.deinit(self.allocator);
        self.known_nodes.deinit(self.allocator);
        self.bindings.deinit(self.allocator);
        self.awaited.deinit(self.allocator);
        self.navigation.deinit(self.allocator);
        self.interception.deinit(self.allocator);
        self.overrides.deinit(self.allocator);
        self.bodies.deinit(self.allocator);
        if (self.completed_trace) |*ct| ct.deinit();
    }

    pub fn clearCompletedTrace(self: *DevToolsBridge) void {
        if (self.completed_trace) |*ct| {
            ct.deinit();
            self.completed_trace = null;
        }
    }

    /// What clients call a node.
    pub fn numberOf(self: *const DevToolsBridge, node: NodeId) u64 {
        return self.first_node + node;
    }

    /// Null for a number of an earlier document.
    pub fn nodeAt(self: *const DevToolsBridge, number: i64) ?NodeId {
        const given = std.math.cast(u64, number) orelse return null;
        return std.math.cast(NodeId, std.math.sub(u64, given, self.first_node) catch return null);
    }

    pub const noteNavigation = notes_mod.noteNavigation;
    /// Has a client get at what came for a request, once it hears of the end of that.
    pub fn keepBody(self: *DevToolsBridge, request: u64, content_type: ?[]const u8, bytes: []const u8) void {
        if (self.network_enabled) self.bodies.keep(self.allocator, request, content_type, bytes);
    }

    pub const nextRequestId = notes_mod.nextRequestId;
    pub const noteSent = notes_mod.noteSent;
    pub const writeName = notes_mod.writeName;
    pub const noteNetworkResponseReceived = notes_mod.noteNetworkResponseReceived;
    pub const noteNetworkLoadingFinished = notes_mod.noteNetworkLoadingFinished;
    pub const noteNetworkLoadingFailed = notes_mod.noteNetworkLoadingFailed;
    pub const noteCspViolation = notes_mod.noteCspViolation;
    pub const noteSsrfBlock = notes_mod.noteSsrfBlock;
    pub const clearRemoteObjects = remote_objects_mod.clearRemoteObjects;
    pub const registerRemoteObject = remote_objects_mod.registerRemoteObject;
    pub const findRemoteObject = remote_objects_mod.findRemoteObject;
    pub const releaseRemoteObject = remote_objects_mod.releaseRemoteObject;
};
