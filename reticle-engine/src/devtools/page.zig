const std = @import("std");
const storage_mod = @import("storage");
const BrowserEngine = @import("../engine.zig").BrowserEngine;
const Bridge = @import("../bridge.zig").Bridge;
const bridge_frames = @import("../bridge/frames.zig");
const EngineState = @import("../engine/state.zig").EngineState;
const contexts = @import("contexts.zig");
const document_writing = @import("../engine/document_writing.zig");
const frames = @import("frames.zig");
const Request = @import("request.zig").Request;
const runtime = @import("runtime.zig");

const Allocator = std.mem.Allocator;

/// Names the document that a frame shows, or will show.
pub const LoaderId = struct {
    number: u64,
    /// One of a frame has the name of the request that brought it.
    is_request: bool = false,

    pub fn jsonStringify(id: LoaderId, json: anytype) !void {
        try json.print("\"{s}-{d}\"", .{ if (id.is_request) "req" else "loader", id.number });
    }
};

pub fn loaderOf(st: *const EngineState) LoaderId {
    return if (st.isPage()) .{ .number = st.devtools.loader_seq } else .{ .number = st.place.loader, .is_request = true };
}

const Frame = struct {
    id: frames.Name,
    parentId: ?frames.Name = null,
    loaderId: LoaderId,
    name: ?[]const u8 = null,
    url: []const u8,
    domainAndRegistry: []const u8,
    securityOrigin: []const u8,
    mimeType: []const u8 = "text/html",
    secureContextType: []const u8,
    crossOriginIsolatedContextType: []const u8 = "NotIsolated",
    gatedAPIFeatures: []const []const u8 = &.{},

    pub const jsonStringify = WithoutNulls(Frame).write;
};

const Tree = struct {
    frame: Frame,
    childFrames: ?[]const Tree,

    pub const jsonStringify = WithoutNulls(Tree).write;
};

/// Clients take a member that is null for one that says something.
fn WithoutNulls(comptime T: type) type {
    return struct {
        fn write(value: T, json: anytype) !void {
            try json.beginObject();
            inline for (@typeInfo(T).@"struct".field_names) |name| {
                const member = @field(value, name);
                const is_null = @typeInfo(@TypeOf(member)) == .optional and member == null;
                if (!is_null) {
                    try json.objectField(name);
                    try json.write(member);
                }
            }
            try json.endObject();
        }
    };
}

/// What the element of a frame calls it.
fn nameIn(parent: *Bridge, frame: ?*const bridge_frames.Frame) ?[]const u8 {
    const name = parent.dom.getAttribute((frame orelse return null).element, "name") orelse return null;
    return if (std.unicode.utf8ValidateSlice(name)) name else null;
}

/// `origin` as `contexts.originOf` gives it.
pub fn frameOf(st: *EngineState, origin: []const u8) Frame {
    const own = &st.current_origin;
    return .{
        .id = frames.nameOf(st.devtools, st.place.frame),
        .parentId = if (st.bridge.parent) |parent| frames.nameOf(st.devtools, EngineState.of(parent).place.frame) else null,
        .loaderId = loaderOf(st),
        .name = if (st.bridge.parent) |parent| nameIn(parent, bridge_frames.holding(&st.bridge)) else null,
        // As in Chrome, by which clients know that another document is to come.
        .url = if (st.isPage() and st.devtools.is_unstarted) ":" else st.current_url,
        .domainAndRegistry = if (own.is_opaque) "" else storage_mod.origin.registrableDomain(own.host) orelse "",
        .securityOrigin = origin,
        .secureContextType = if (own.is_opaque or std.mem.eql(u8, own.scheme, "http")) "InsecureScheme" else "Secure",
    };
}

/// The page stays where it is and gets what a script of its own would write.
pub fn setDocumentContent(it: Request) ![]u8 {
    const st = it.engine.state;
    const html = it.string("html") orelse return it.invalid("html: a string is required");
    const frame = it.string("frameId") orelse return it.invalid("frameId: a string is required");
    if (!std.mem.eql(u8, frame, st.devtools.frame_id)) return it.refuse("No frame for given id found");
    st.js.resetInstructionCount();
    write(it.engine, html) catch |err| try it.engine.noteScriptFailure("setDocumentContent", err);
    try runtime.leave(it.engine);
    return it.done();
}

fn write(engine: *BrowserEngine, html: []const u8) !void {
    const document = engine.state.dom.root;
    try document_writing.openDocument(engine, document);
    try document_writing.writeDocument(engine, document, html);
    try document_writing.closeDocument(engine, document);
    try engine.state.js.drainMicrotasks();
}

fn treeOf(arena: Allocator, st: *EngineState) Allocator.Error!Tree {
    const origin = try contexts.originOf(&.{ .state = st });
    defer st.allocator.free(origin);
    const all = st.bridge.frames.items;
    const children = try arena.alloc(Tree, all.len);
    for (all, children) |*frame, *child| child.* = if (frame.window) |window| try treeOf(arena, .of(window)) else .{
        // Nothing of its document is known here.
        .frame = .{
            .id = frames.nameOf(st.devtools, frame.number),
            .parentId = frames.nameOf(st.devtools, st.place.frame),
            .loaderId = .{ .number = frame.number, .is_request = true },
            .name = nameIn(&st.bridge, frame),
            .url = "",
            .domainAndRegistry = "",
            .securityOrigin = "://",
            .secureContextType = "InsecureScheme",
        },
        .childFrames = null,
    };
    return .{ .frame = frameOf(st, try arena.dupe(u8, origin)), .childFrames = if (children.len > 0) children else null };
}

pub fn getFrameTree(it: Request) ![]u8 {
    var arena: std.heap.ArenaAllocator = .init(it.allocator);
    defer arena.deinit();
    return it.answer(.{ .frameTree = try treeOf(arena.allocator(), it.engine.state) });
}
